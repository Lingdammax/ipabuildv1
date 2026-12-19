import AVFoundation
import Flutter
import Foundation
import UIKit

/// Sub-millisecond polyphonic iOS SFX mixer backed by `AVAudioEngine` and
/// RAM-resident `AVAudioPCMBuffer` instances.
///
/// Replaces `audioplayers_darwin`'s streaming `AVPlayer` SFX pipeline (which
/// ignores `PlayerMode.lowLatency` on iOS and incurs 80-200 ms of CoreMedia
/// seek/queue lag per hit) with a 32-voice persistently-running
/// `AVAudioPlayerNode` pool running at a 5 ms hardware I/O buffer duration.
///
/// OPT-6 / iOS-R6 lock-free, click-free scheduling:
/// - All 32 `AVAudioPlayerNode` voices remain persistently in the playing state
///   after engine start and across route/configuration/interruption recovery,
///   eliminating main-thread `node.stop()`/`node.play()` timeline lock contention
///   on the hit hot path.
/// - Each voice tracks `busyUntilUptimeNs` (monotonic uptime nanoseconds). On
///   `playSound()`, an idle-first rotating scan prefers a naturally finished
///   voice (`nowNs >= busyUntilUptimeNs[idx]`) and schedules with `options: []`
///   (zero click/pop truncation). Only when all 32 voices are busy does it steal
///   the voice with the earliest `busyUntilUptimeNs` using `options: .interrupts`.
///
/// Threading contract:
/// - All `AVAudioEngine`, `voiceNodes`, `busyUntilUptimeNs`, `buffers`, and
///   volume state mutations are strictly serialized on the main thread (Flutter's
///   `MethodChannel` thread), giving zero thread-hop latency on `play()` while
///   eliminating data races with `NotificationCenter` callbacks.
/// - Heavy WAV file I/O and `AVAudioConverter` resampling run asynchronously
///   on `decodeQueue` and commit resulting `AVAudioPCMBuffer`s on main.
final class ChuniIosAudioMixer: NSObject, FlutterPlugin {
  static let channelName = "chuniport/ios_sfx"

  private static let voiceCount = 32
  private static let preferredSampleRate: Double = 48000.0
  private static let preferredIOBufferDuration: TimeInterval = 0.005
  /// Hard safety ceiling (~20s @ 48kHz) so malformed WAV headers cannot OOM.
  private static let maxPreloadFrameCount: Int64 = 48000 * 20
  /// Two 5 ms hardware I/O slices of safety margin added to buffer duration so
  /// a voice is only treated as idle once CoreAudio has finished draining it.
  private static let voiceDrainMarginNs: Double = 10_000_000.0

  /// Canonical `SfxKind` enum order matching `lib/audio/sfx_synthesizer.dart`
  /// for O(1) compact `[kindIndex, volume]` IPC dispatch without string hashing.
  private static let canonicalKindNames: [String] = [
    "tap",
    "exTap",
    "flick",
    "air",
    "airUp",
    "airDown",
    "airAction",
    "slide",
    "hold",
    "holdTick",
    "damage",
    "metronome",
    "metronomeAccent",
    "wheelTick",
    "genreSwitch",
    "diffSwitch",
    "confirm",
    "cancel",
    "shutterClose",
    "shutterOpen",
    "cardScan",
    "rankStamp",
    "ratingUp",
  ]

  private static let kindNameToIndex: [String: Int] = {
    let names = ChuniIosAudioMixer.canonicalKindNames
    var map: [String: Int] = [:]
    map.reserveCapacity(names.count)
    for (idx, name) in names.enumerated() {
      map[name] = idx
    }
    return map
  }()

  private struct CachedBuffer {
    let buffer: AVAudioPCMBuffer
    let durationNs: UInt64
  }

  private var engine = AVAudioEngine()
  private let canonicalFormat: AVAudioFormat
  private let decodeQueue = DispatchQueue(
    label: "com.chuniport.ios_sfx.decode",
    qos: .userInitiated
  )

  private var methodChannel: FlutterMethodChannel?
  private var voiceNodes: [AVAudioPlayerNode] = []
  private var busyUntilUptimeNs: [UInt64] = []
  private var nextVoiceIndex: Int = 0
  private var buffers: [String: CachedBuffer] = [:]
  private var buffersByIndex: [CachedBuffer?] = Array(
    repeating: nil,
    count: ChuniIosAudioMixer.canonicalKindNames.count
  )
  private var masterVolume: Float = 1.0
  private var isGraphConfigured: Bool = false
  private var voicesPrimed: Bool = false
  private var isObservingNotifications: Bool = false
  private var isEngineConfigObserverRegistered: Bool = false
  private var isInterrupted: Bool = false
  private var isDetached: Bool = false

  override init() {
    guard let format = AVAudioFormat(
      standardFormatWithSampleRate: ChuniIosAudioMixer.preferredSampleRate,
      channels: 2
    ) else {
      preconditionFailure("Unable to create 48kHz stereo float32 canonical AVAudioFormat")
    }
    self.canonicalFormat = format
    super.init()
  }

  deinit {
    removeObservers()
    stopEngineInternal()
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    _ = registerAndCreate(with: registrar)
  }

  @discardableResult
  static func registerAndCreate(with registrar: FlutterPluginRegistrar) -> ChuniIosAudioMixer {
    let channel = FlutterMethodChannel(
      name: channelName,
      binaryMessenger: registrar.messenger()
    )
    let instance = ChuniIosAudioMixer()
    instance.methodChannel = channel
    registrar.addMethodCallDelegate(instance, channel: channel)
    return instance
  }

  func detachFromEngine(for registrar: FlutterPluginRegistrar) {
    runOnMain { [weak self] in
      guard let self = self else { return }
      self.isDetached = true
      self.disposeMixer()
      self.methodChannel?.setMethodCallHandler(nil)
      self.methodChannel = nil
    }
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    runOnMain { [weak self] in
      guard let self = self else {
        result(false)
        return
      }
      self.handleOnMain(call, result: result)
    }
  }

  private func handleOnMain(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "initialize":
      let ready = ensureEngineRunning()
      result(ready)

    case "preload":
      guard let args = call.arguments as? [String: Any],
            let kind = args["kind"] as? String,
            let path = args["path"] as? String,
            !kind.isEmpty,
            !path.isEmpty else {
        result(false)
        return
      }
      let explicitIndex = args["kindIndex"].flatMap { ChuniIosAudioMixer.parseKindIndex($0) }
      preloadBuffer(kind: kind, kindIndex: explicitIndex, path: path, result: result)

    case "play":
      // Fast path: compact 2-element list `[kindIndex, volume]` or `[kindName, volume]`.
      if let list = call.arguments as? [Any], list.count >= 2 {
        let rawVolume = (list[1] as? NSNumber)?.floatValue ?? 1.0
        let clampedVolume = clampUnitVolume(rawVolume)
        if let kindIndex = ChuniIosAudioMixer.parseKindIndex(list[0]) {
          result(playSound(kindIndex: kindIndex, volume: clampedVolume))
          return
        }
        if let kindName = list[0] as? String, !kindName.isEmpty {
          result(playSound(kind: kindName, volume: clampedVolume))
          return
        }
        result(false)
        return
      }

      // Backward-compatible map path: `{'kind': kindNameOrIndex, 'volume': volume}`.
      guard let args = call.arguments as? [String: Any],
            let rawKind = args["kind"] else {
        result(false)
        return
      }
      let rawVolume = (args["volume"] as? NSNumber)?.floatValue ?? 1.0
      let clampedVolume = clampUnitVolume(rawVolume)
      if let kindName = rawKind as? String, !kindName.isEmpty {
        result(playSound(kind: kindName, volume: clampedVolume))
        return
      }
      if let kindIndex = ChuniIosAudioMixer.parseKindIndex(rawKind) {
        result(playSound(kindIndex: kindIndex, volume: clampedVolume))
        return
      }
      result(false)

    case "setVolume":
      if let args = call.arguments as? [String: Any],
         let rawVolumeNum = args["volume"] as? NSNumber,
         CFGetTypeID(rawVolumeNum) != CFBooleanGetTypeID() {
        setMasterVolume(clampUnitVolume(rawVolumeNum.floatValue))
        result(nil)
        return
      }
      if let rawVolumeNum = call.arguments as? NSNumber,
         CFGetTypeID(rawVolumeNum) != CFBooleanGetTypeID() {
        setMasterVolume(clampUnitVolume(rawVolumeNum.floatValue))
        result(nil)
        return
      }
      result(nil)

    case "stopAll":
      stopAllVoices(rearmIfRunning: true)
      result(nil)

    case "dispose":
      disposeMixer()
      result(nil)

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  func handleAppDidBecomeActive() {
    runOnMain { [weak self] in
      guard let self = self, self.isGraphConfigured, !self.isDetached else { return }
      self.isInterrupted = false
      self.voicesPrimed = false
      self.configureAudioSession(forcePreferences: false)
      _ = self.ensureEngineRunning()
    }
  }

  // MARK: - Main-Thread Serialization Helper

  private func runOnMain(_ block: @escaping () -> Void) {
    if Thread.isMainThread {
      block()
    } else {
      DispatchQueue.main.async(execute: block)
    }
  }

  private func clampUnitVolume(_ value: Float) -> Float {
    guard value.isFinite else { return 1.0 }
    return max(0.0, min(1.0, value))
  }

  private static func parseKindIndex(_ value: Any) -> Int? {
    guard let num = value as? NSNumber,
          CFGetTypeID(num) != CFBooleanGetTypeID() else {
      return nil
    }
    return Int(exactly: num)
  }

  private static func computeBufferDurationNs(_ buffer: AVAudioPCMBuffer) -> UInt64 {
    let sampleRate = buffer.format.sampleRate
    guard buffer.frameLength > 0, sampleRate.isFinite, sampleRate > 0 else {
      return 0
    }
    let seconds = Double(buffer.frameLength) / sampleRate
    guard seconds.isFinite, seconds > 0 else {
      return 0
    }
    let totalNs = (seconds * 1_000_000_000.0) + ChuniIosAudioMixer.voiceDrainMarginNs
    guard totalNs.isFinite, totalNs > 0 else {
      return 0
    }
    let maxSafeNs: Double = 1.0e18
    return totalNs >= maxSafeNs ? UInt64(1_000_000_000_000_000_000) : UInt64(totalNs)
  }

  // MARK: - Audio Session & Engine Graph

  /// Configures `AVAudioSession` for `.playback` + `[.mixWithOthers]` so
  /// `AVAudioEngine` coexists cleanly with `audioplayers_darwin`'s BGM
  /// `AVPlayer` without interrupting or silencing BGM.
  ///
  /// Only calls `setCategory` when the current session drifted away from
  /// `.playback` + `.mixWithOthers` to avoid feedback loops on `.categoryChange`
  /// notifications and audio glitches during live BGM playback.
  private func configureAudioSession(forcePreferences: Bool) {
    let session = AVAudioSession.sharedInstance()
    do {
      let needsCategoryUpdate =
        session.category != .playback ||
        session.mode != .default ||
        !session.categoryOptions.contains(.mixWithOthers)

      if needsCategoryUpdate {
        try session.setCategory(
          .playback,
          mode: .default,
          options: [.mixWithOthers]
        )
      }

      if forcePreferences || needsCategoryUpdate {
        try session.setPreferredSampleRate(ChuniIosAudioMixer.preferredSampleRate)
        try session.setPreferredIOBufferDuration(ChuniIosAudioMixer.preferredIOBufferDuration)
      }

      try session.setActive(true)
    } catch {
      // Best-effort session tuning; never crash if the system temporarily
      // rejects a preference change (e.g. phone call or Bluetooth transition).
    }
  }

  private func setupGraphIfNeeded() {
    guard !isGraphConfigured else { return }

    registerObserversIfNeeded()

    var nodes: [AVAudioPlayerNode] = []
    nodes.reserveCapacity(ChuniIosAudioMixer.voiceCount)
    let mixer = engine.mainMixerNode
    mixer.outputVolume = masterVolume

    for _ in 0..<ChuniIosAudioMixer.voiceCount {
      let node = AVAudioPlayerNode()
      engine.attach(node)
      engine.connect(node, to: mixer, format: canonicalFormat)
      nodes.append(node)
    }

    // Explicitly connect mainMixerNode -> outputNode with `format: nil` so
    // CoreAudio HAL automatically adapts canonical 48kHz stereo float32 to any
    // hardware output rate/channel layout (Speaker, AirPods, Bluetooth, USB DAC).
    engine.connect(mixer, to: engine.outputNode, format: nil)

    voiceNodes = nodes
    busyUntilUptimeNs = Array(repeating: 0, count: nodes.count)
    nextVoiceIndex = 0
    voicesPrimed = false
    isGraphConfigured = true
  }

  /// Re-wires every voice node (`canonicalFormat`) and `mainMixerNode -> outputNode`
  /// (`format: nil`) after an `AVAudioEngineConfigurationChange` or route switch
  /// WITHOUT discarding any preloaded RAM `AVAudioPCMBuffer` instances.
  private func reconnectGraphKeepingBuffers() {
    guard !isDetached else { return }

    stopEngineInternal()

    if !isGraphConfigured || voiceNodes.isEmpty {
      isGraphConfigured = false
      setupGraphIfNeeded()
      return
    }

    let mixer = engine.mainMixerNode
    mixer.outputVolume = masterVolume

    for node in voiceNodes {
      if node.engine !== engine {
        engine.attach(node)
      }
      engine.connect(node, to: mixer, format: canonicalFormat)
    }
    engine.connect(mixer, to: engine.outputNode, format: nil)
    resetVoiceBusyTimestamps()
    voicesPrimed = false
  }

  /// Tears down and recreates the `AVAudioEngine` instance after
  /// `AVAudioSession.mediaServicesWereResetNotification`, preserving all
  /// RAM-resident `buffers` and `masterVolume`.
  private func rebuildEngineAfterMediaServicesReset() {
    guard !isDetached else { return }

    removeEngineConfigObserver()
    stopEngineInternal()
    voiceNodes.removeAll()
    busyUntilUptimeNs.removeAll()
    nextVoiceIndex = 0
    voicesPrimed = false
    isGraphConfigured = false

    engine = AVAudioEngine()
    registerEngineConfigObserverIfNeeded()
    configureAudioSession(forcePreferences: true)
    setupGraphIfNeeded()
    _ = ensureEngineRunning()
  }

  private func resetVoiceBusyTimestamps() {
    if busyUntilUptimeNs.count != voiceNodes.count {
      busyUntilUptimeNs = Array(repeating: 0, count: voiceNodes.count)
    } else {
      for i in 0..<busyUntilUptimeNs.count {
        busyUntilUptimeNs[i] = 0
      }
    }
  }

  /// Transitions all attached `AVAudioPlayerNode` voices into the persistent
  /// playing state so the hit hot path never needs `node.stop()`/`node.play()`.
  private func primeAllVoicesPlaying(resetBusyTimers: Bool) {
    guard !isDetached, engine.isRunning, !voiceNodes.isEmpty else {
      return
    }
    if resetBusyTimers || busyUntilUptimeNs.count != voiceNodes.count {
      resetVoiceBusyTimestamps()
    }
    for (idx, node) in voiceNodes.enumerated() {
      if node.engine === engine && !node.isPlaying {
        node.play()
        if idx < busyUntilUptimeNs.count {
          busyUntilUptimeNs[idx] = 0
        }
      }
    }
    voicesPrimed = true
  }

  @discardableResult
  private func ensureEngineRunning() -> Bool {
    guard !isDetached else { return false }

    if !isGraphConfigured {
      configureAudioSession(forcePreferences: true)
      setupGraphIfNeeded()
    }

    if engine.isRunning {
      if !voicesPrimed {
        primeAllVoicesPlaying(resetBusyTimers: false)
      }
      return true
    }

    voicesPrimed = false
    configureAudioSession(forcePreferences: false)
    engine.prepare()
    do {
      try engine.start()
      if engine.isRunning {
        primeAllVoicesPlaying(resetBusyTimers: true)
        return true
      }
    } catch {
      // First start failed (e.g. hardware format changed since graph setup);
      // reconnect graph keeping all buffers intact and retry once.
    }

    reconnectGraphKeepingBuffers()
    configureAudioSession(forcePreferences: true)
    engine.prepare()
    do {
      try engine.start()
      if engine.isRunning {
        primeAllVoicesPlaying(resetBusyTimers: true)
        return true
      }
      return false
    } catch {
      return false
    }
  }

  // MARK: - Master Volume, Preload & Zero-Lag Playback

  private func setMasterVolume(_ volume: Float) {
    masterVolume = volume
    guard isGraphConfigured, !isDetached else { return }
    engine.mainMixerNode.outputVolume = masterVolume
  }

  private func storeDecodedBuffer(
    kind: String,
    kindIndex: Int?,
    buffer: AVAudioPCMBuffer
  ) {
    let durationNs = ChuniIosAudioMixer.computeBufferDurationNs(buffer)
    let entry = CachedBuffer(buffer: buffer, durationNs: durationNs)
    buffers[kind] = entry

    let resolvedIndex = kindIndex ?? ChuniIosAudioMixer.kindNameToIndex[kind]
    if let idx = resolvedIndex, idx >= 0, idx < 64 {
      if idx >= buffersByIndex.count {
        let missingCount = idx - buffersByIndex.count + 1
        buffersByIndex.append(
          contentsOf: Array<CachedBuffer?>(repeating: nil, count: missingCount)
        )
      }
      buffersByIndex[idx] = entry
    }
  }

  private func preloadBuffer(
    kind: String,
    kindIndex: Int?,
    path: String,
    result: @escaping FlutterResult
  ) {
    guard !isDetached else {
      result(false)
      return
    }

    let targetFormat = canonicalFormat
    decodeQueue.async { [weak self] in
      let decoded = ChuniIosAudioMixer.decodeWavToCanonicalBuffer(
        path: path,
        canonicalFormat: targetFormat
      )
      DispatchQueue.main.async {
        guard let self = self,
              !self.isDetached,
              let buffer = decoded,
              buffer.frameLength > 0,
              ChuniIosAudioMixer.formatMatchesCanonical(
                buffer.format,
                canonical: self.canonicalFormat
              ) else {
          result(false)
          return
        }
        self.storeDecodedBuffer(kind: kind, kindIndex: kindIndex, buffer: buffer)
        _ = self.ensureEngineRunning()
        result(true)
      }
    }
  }

  private func playSound(kind: String, volume: Float) -> Bool {
    guard !isDetached else { return false }

    // Intentional silence (SFX volume muted or zero per-hit gain) succeeds as a
    // clean no-op without triggering error fallbacks on the Dart side.
    if volume <= 0.001 || masterVolume <= 0.001 {
      return true
    }

    guard let entry = buffers[kind] else {
      return false
    }
    return playCachedBuffer(entry, volume: volume)
  }

  private func playSound(kindIndex: Int, volume: Float) -> Bool {
    guard !isDetached else { return false }

    if volume <= 0.001 || masterVolume <= 0.001 {
      return true
    }

    guard kindIndex >= 0,
          kindIndex < buffersByIndex.count,
          let entry = buffersByIndex[kindIndex] else {
      return false
    }
    return playCachedBuffer(entry, volume: volume)
  }

  private func playCachedBuffer(_ entry: CachedBuffer, volume: Float) -> Bool {
    let buffer = entry.buffer
    guard buffer.frameLength > 0,
          ChuniIosAudioMixer.formatMatchesCanonical(
            buffer.format,
            canonical: canonicalFormat
          ) else {
      return false
    }

    guard ensureEngineRunning(),
          engine.isRunning,
          !voiceNodes.isEmpty else {
      return false
    }

    let count = voiceNodes.count
    if busyUntilUptimeNs.count != count {
      busyUntilUptimeNs = Array(repeating: 0, count: count)
    }

    let nowNs = DispatchTime.now().uptimeNanoseconds
    var selectedIndex = -1
    var earliestIndex = nextVoiceIndex % count
    var earliestBusyUntil = UInt64.max

    // Idle-first rotating scan: pick a naturally finished voice so we schedule
    // with `options: []` (zero stop/play lock AND zero `.interrupts` click/pop).
    for offset in 0..<count {
      let idx = (nextVoiceIndex + offset) % count
      let busyUntil = busyUntilUptimeNs[idx]
      if nowNs >= busyUntil {
        selectedIndex = idx
        break
      }
      if busyUntil < earliestBusyUntil {
        earliestBusyUntil = busyUntil
        earliestIndex = idx
      }
    }

    var usedInterruptFallback = false
    if selectedIndex < 0 {
      selectedIndex = earliestIndex
      usedInterruptFallback = true
    }

    nextVoiceIndex = (selectedIndex + 1) % count
    var node = voiceNodes[selectedIndex]

    if node.engine !== engine {
      reconnectGraphKeepingBuffers()
      guard ensureEngineRunning(),
            engine.isRunning,
            !voiceNodes.isEmpty else {
        return false
      }
      selectedIndex = 0
      usedInterruptFallback = false
      node = voiceNodes[0]
      nextVoiceIndex = voiceNodes.count > 1 ? 1 : 0
      guard node.engine === engine else {
        return false
      }
    }

    // Final invariant guard: `node.play()` throws an uncatchable Obj-C
    // NSInternalInconsistencyException if `engine.isRunning == false` or
    // `node.engine == nil`.
    guard engine.isRunning, node.engine === engine else {
      return false
    }

    // NEVER call `node.stop()` on the hot path; keep voices persistently playing.
    node.volume = volume
    if !node.isPlaying {
      node.play()
    }
    let scheduleOptions: AVAudioPlayerNodeBufferOptions = usedInterruptFallback ? .interrupts : []
    node.scheduleBuffer(buffer, at: nil, options: scheduleOptions, completionHandler: nil)

    let (endNs, overflow) = nowNs.addingReportingOverflow(entry.durationNs)
    if selectedIndex < busyUntilUptimeNs.count {
      busyUntilUptimeNs[selectedIndex] = overflow ? UInt64.max : endNs
    }
    return true
  }

  private func stopAllVoices(rearmIfRunning: Bool) {
    for node in voiceNodes {
      if node.engine === engine && node.isPlaying {
        node.stop()
      }
    }
    resetVoiceBusyTimestamps()
    voicesPrimed = false
    if rearmIfRunning && !isDetached && !isInterrupted && engine.isRunning {
      primeAllVoicesPlaying(resetBusyTimers: true)
    }
  }

  private func stopEngineInternal() {
    for node in voiceNodes {
      if node.engine === engine {
        node.stop()
      }
    }
    if engine.isRunning {
      engine.stop()
    }
    resetVoiceBusyTimestamps()
    voicesPrimed = false
  }

  private func disposeMixer() {
    removeObservers()
    stopEngineInternal()
    for node in voiceNodes {
      if node.engine === engine {
        engine.detach(node)
      }
    }
    voiceNodes.removeAll()
    busyUntilUptimeNs.removeAll()
    buffers.removeAll()
    buffersByIndex = Array(
      repeating: nil,
      count: ChuniIosAudioMixer.canonicalKindNames.count
    )
    nextVoiceIndex = 0
    voicesPrimed = false
    isGraphConfigured = false
    isInterrupted = false
  }

  // MARK: - WAV Decoding & Format Normalization

  private static func formatMatchesCanonical(
    _ format: AVAudioFormat,
    canonical: AVAudioFormat
  ) -> Bool {
    return format.sampleRate == canonical.sampleRate &&
      format.channelCount == canonical.channelCount &&
      format.commonFormat == canonical.commonFormat &&
      format.isInterleaved == canonical.isInterleaved
  }

  private static func decodeWavToCanonicalBuffer(
    path: String,
    canonicalFormat: AVAudioFormat
  ) -> AVAudioPCMBuffer? {
    let url = URL(fileURLWithPath: path)
    let fileManager = FileManager.default
    guard fileManager.fileExists(atPath: url.path) else {
      return nil
    }

    // Guard against 0-byte or truncated files before invoking CoreAudio.
    guard let attrs = try? fileManager.attributesOfItem(atPath: url.path),
          let fileSize = (attrs[.size] as? NSNumber)?.int64Value,
          fileSize > 44 else {
      return nil
    }

    do {
      let audioFile = try AVAudioFile(forReading: url)
      let fileLength = audioFile.length
      guard fileLength > 0,
            fileLength <= ChuniIosAudioMixer.maxPreloadFrameCount,
            fileLength <= Int64(UInt32.max) else {
        return nil
      }

      let processingFormat = audioFile.processingFormat
      guard processingFormat.sampleRate > 0,
            processingFormat.channelCount > 0 else {
        return nil
      }

      let frameCount = AVAudioFrameCount(fileLength)
      guard let sourceBuffer = AVAudioPCMBuffer(
        pcmFormat: processingFormat,
        frameCapacity: frameCount
      ) else {
        return nil
      }

      try audioFile.read(into: sourceBuffer)
      guard sourceBuffer.frameLength > 0 else {
        return nil
      }

      if formatMatchesCanonical(processingFormat, canonical: canonicalFormat) {
        return sourceBuffer
      }

      guard let converter = AVAudioConverter(
        from: processingFormat,
        to: canonicalFormat
      ) else {
        return nil
      }

      if processingFormat.channelCount == 1 && canonicalFormat.channelCount == 2 {
        converter.channelMap = [NSNumber(value: 0), NSNumber(value: 0)]
      }
      converter.reset()

      let sampleRateRatio = canonicalFormat.sampleRate / processingFormat.sampleRate
      guard sampleRateRatio.isFinite && sampleRateRatio > 0 else {
        return nil
      }

      let estimatedFrames = ceil(Double(sourceBuffer.frameLength) * sampleRateRatio)
      guard estimatedFrames.isFinite,
            estimatedFrames > 0,
            estimatedFrames <= Double(ChuniIosAudioMixer.maxPreloadFrameCount) else {
        return nil
      }

      let outputCapacity = max(AVAudioFrameCount(estimatedFrames) + 1024, 1)
      guard let convertedBuffer = AVAudioPCMBuffer(
        pcmFormat: canonicalFormat,
        frameCapacity: outputCapacity
      ) else {
        return nil
      }

      let chunkCapacity: AVAudioFrameCount = min(outputCapacity, 8192)
      guard let chunkBuffer = AVAudioPCMBuffer(
        pcmFormat: canonicalFormat,
        frameCapacity: chunkCapacity
      ) else {
        return nil
      }

      var didSupplyInput = false
      var totalFramesWritten: AVAudioFrameCount = 0
      let channelCount = Int(canonicalFormat.channelCount)
      let maxIterations = Int(outputCapacity / max(chunkCapacity, 1)) + 32
      var iterations = 0

      while totalFramesWritten < outputCapacity && iterations < maxIterations {
        iterations += 1
        chunkBuffer.frameLength = 0
        var convertError: NSError?

        let status = converter.convert(to: chunkBuffer, error: &convertError) { _, outStatus in
          if didSupplyInput {
            outStatus.pointee = .endOfStream
            return nil
          }
          didSupplyInput = true
          outStatus.pointee = .haveData
          return sourceBuffer
        }

        if status == .error || convertError != nil {
          return nil
        }

        let produced = chunkBuffer.frameLength
        if produced > 0 {
          let remaining = outputCapacity - totalFramesWritten
          let framesToCopy = min(produced, remaining)
          if framesToCopy > 0,
             let srcChannels = chunkBuffer.floatChannelData,
             let dstChannels = convertedBuffer.floatChannelData {
            let byteCount = Int(framesToCopy) * MemoryLayout<Float>.size
            for ch in 0..<channelCount {
              memcpy(
                dstChannels[ch].advanced(by: Int(totalFramesWritten)),
                srcChannels[ch],
                byteCount
              )
            }
            totalFramesWritten += framesToCopy
          }
        }

        if status == .endOfStream || status == .inputRanDry || produced == 0 {
          break
        }
      }

      guard totalFramesWritten > 0 else {
        return nil
      }
      convertedBuffer.frameLength = totalFramesWritten
      return convertedBuffer
    } catch {
      return nil
    }
  }

  // MARK: - Interruption, Route Change & Engine Configuration Recovery

  private func registerObserversIfNeeded() {
    guard !isObservingNotifications else { return }
    isObservingNotifications = true

    let center = NotificationCenter.default
    let session = AVAudioSession.sharedInstance()
    center.addObserver(
      self,
      selector: #selector(handleAudioSessionInterruption(_:)),
      name: AVAudioSession.interruptionNotification,
      object: session
    )
    center.addObserver(
      self,
      selector: #selector(handleAudioSessionRouteChange(_:)),
      name: AVAudioSession.routeChangeNotification,
      object: session
    )
    center.addObserver(
      self,
      selector: #selector(handleMediaServicesWereReset(_:)),
      name: AVAudioSession.mediaServicesWereResetNotification,
      object: session
    )
    center.addObserver(
      self,
      selector: #selector(handleDidBecomeActiveNotification(_:)),
      name: UIApplication.didBecomeActiveNotification,
      object: nil
    )
    registerEngineConfigObserverIfNeeded()
  }

  private func registerEngineConfigObserverIfNeeded() {
    guard !isEngineConfigObserverRegistered else { return }
    isEngineConfigObserverRegistered = true
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(handleAudioEngineConfigurationChange(_:)),
      name: NSNotification.Name.AVAudioEngineConfigurationChange,
      object: engine
    )
  }

  private func removeEngineConfigObserver() {
    guard isEngineConfigObserverRegistered else { return }
    isEngineConfigObserverRegistered = false
    NotificationCenter.default.removeObserver(
      self,
      name: NSNotification.Name.AVAudioEngineConfigurationChange,
      object: engine
    )
  }

  private func removeObservers() {
    guard isObservingNotifications || isEngineConfigObserverRegistered else { return }
    isObservingNotifications = false
    isEngineConfigObserverRegistered = false
    NotificationCenter.default.removeObserver(self)
  }

  @objc private func handleAudioSessionInterruption(_ notification: Notification) {
    guard let userInfo = notification.userInfo,
          let rawType = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
          let type = AVAudioSession.InterruptionType(rawValue: rawType) else {
      return
    }

    DispatchQueue.main.async { [weak self] in
      guard let self = self, !self.isDetached, self.isGraphConfigured else { return }
      switch type {
      case .began:
        self.isInterrupted = true
        self.stopAllVoices(rearmIfRunning: false)
        if self.engine.isRunning {
          self.engine.pause()
        }
      case .ended:
        self.isInterrupted = false
        self.voicesPrimed = false
        self.configureAudioSession(forcePreferences: false)
        _ = self.ensureEngineRunning()
      @unknown default:
        break
      }
    }
  }

  @objc private func handleAudioSessionRouteChange(_ notification: Notification) {
    guard let userInfo = notification.userInfo,
          let rawReason = userInfo[AVAudioSessionRouteChangeReasonKey] as? UInt,
          let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason) else {
      return
    }

    switch reason {
    case .newDeviceAvailable, .oldDeviceUnavailable, .override, .routeConfigurationChange:
      DispatchQueue.main.async { [weak self] in
        guard let self = self, !self.isDetached, self.isGraphConfigured else { return }
        self.reconnectGraphKeepingBuffers()
        self.configureAudioSession(forcePreferences: true)
        _ = self.ensureEngineRunning()
      }
    case .categoryChange:
      DispatchQueue.main.async { [weak self] in
        guard let self = self, !self.isDetached, self.isGraphConfigured, !self.isInterrupted else {
          return
        }
        // Only restore category if another component overrode `.playback` +
        // `.mixWithOthers`, preventing infinite `.categoryChange` loops.
        self.configureAudioSession(forcePreferences: false)
        if !self.engine.isRunning || !self.voicesPrimed {
          _ = self.ensureEngineRunning()
        }
      }
    default:
      break
    }
  }

  @objc private func handleAudioEngineConfigurationChange(_ notification: Notification) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self, !self.isDetached, self.isGraphConfigured else { return }
      self.reconnectGraphKeepingBuffers()
      if !self.isInterrupted {
        self.configureAudioSession(forcePreferences: false)
        _ = self.ensureEngineRunning()
      }
    }
  }

  @objc private func handleMediaServicesWereReset(_ notification: Notification) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self, !self.isDetached else { return }
      self.rebuildEngineAfterMediaServicesReset()
    }
  }

  @objc private func handleDidBecomeActiveNotification(_ notification: Notification) {
    handleAppDidBecomeActive()
  }
}

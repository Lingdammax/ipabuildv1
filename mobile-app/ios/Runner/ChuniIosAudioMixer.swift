import AVFoundation
import Flutter
import Foundation
import UIKit

/// Sub-millisecond polyphonic iOS SFX mixer backed by `AVAudioEngine` and
/// RAM-resident `AVAudioPCMBuffer` instances.
///
/// Replaces `audioplayers_darwin`'s streaming `AVPlayer` SFX pipeline (which
/// ignores `PlayerMode.lowLatency` on iOS and incurs 80-200 ms of CoreMedia
/// seek/queue lag per hit) with a 16-voice `AVAudioPlayerNode` ring buffer
/// running at a 5 ms hardware I/O buffer duration.
///
/// Threading contract:
/// - All `AVAudioEngine`, `voiceNodes`, `buffers`, and volume state mutations
///   are strictly serialized on the main thread (Flutter's `MethodChannel`
///   thread), giving zero thread-hop latency on `play()` while eliminating
///   data races with `NotificationCenter` callbacks.
/// - Heavy WAV file I/O and `AVAudioConverter` resampling run asynchronously
///   on `decodeQueue` and commit resulting `AVAudioPCMBuffer`s on main.
final class ChuniIosAudioMixer: NSObject, FlutterPlugin {
  static let channelName = "chuniport/ios_sfx"

  private static let voiceCount = 16
  private static let preferredSampleRate: Double = 48000.0
  private static let preferredIOBufferDuration: TimeInterval = 0.005
  /// Hard safety ceiling (~20s @ 48kHz) so malformed WAV headers cannot OOM.
  private static let maxPreloadFrameCount: Int64 = 48000 * 20

  private var engine = AVAudioEngine()
  private let canonicalFormat: AVAudioFormat
  private let decodeQueue = DispatchQueue(
    label: "com.chuniport.ios_sfx.decode",
    qos: .userInitiated
  )

  private var methodChannel: FlutterMethodChannel?
  private var voiceNodes: [AVAudioPlayerNode] = []
  private var nextVoiceIndex: Int = 0
  private var buffers: [String: AVAudioPCMBuffer] = [:]
  private var masterVolume: Float = 1.0
  private var isGraphConfigured: Bool = false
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
      preloadBuffer(kind: kind, path: path, result: result)

    case "play":
      guard let args = call.arguments as? [String: Any],
            let kind = args["kind"] as? String,
            !kind.isEmpty else {
        result(false)
        return
      }
      let rawVolume = (args["volume"] as? NSNumber)?.floatValue ?? 1.0
      let clampedVolume = clampUnitVolume(rawVolume)
      let played = playSound(kind: kind, volume: clampedVolume)
      result(played)

    case "setVolume":
      guard let args = call.arguments as? [String: Any],
            let rawVolume = (args["volume"] as? NSNumber)?.floatValue else {
        result(nil)
        return
      }
      setMasterVolume(clampUnitVolume(rawVolume))
      result(nil)

    case "stopAll":
      stopAllVoices()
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
    nextVoiceIndex = 0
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
  }

  /// Tears down and recreates the `AVAudioEngine` instance after
  /// `AVAudioSession.mediaServicesWereResetNotification`, preserving all
  /// RAM-resident `buffers` and `masterVolume`.
  private func rebuildEngineAfterMediaServicesReset() {
    guard !isDetached else { return }

    removeEngineConfigObserver()
    stopEngineInternal()
    voiceNodes.removeAll()
    nextVoiceIndex = 0
    isGraphConfigured = false

    engine = AVAudioEngine()
    registerEngineConfigObserverIfNeeded()
    configureAudioSession(forcePreferences: true)
    setupGraphIfNeeded()
    _ = ensureEngineRunning()
  }

  @discardableResult
  private func ensureEngineRunning() -> Bool {
    guard !isDetached else { return false }

    if !isGraphConfigured {
      configureAudioSession(forcePreferences: true)
      setupGraphIfNeeded()
    }

    if engine.isRunning {
      return true
    }

    configureAudioSession(forcePreferences: false)
    engine.prepare()
    do {
      try engine.start()
      if engine.isRunning {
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
      return engine.isRunning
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

  private func preloadBuffer(
    kind: String,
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
        guard let self = self, !self.isDetached, let buffer = decoded else {
          result(false)
          return
        }
        self.buffers[kind] = buffer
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

    guard let buffer = buffers[kind],
          buffer.frameLength > 0,
          ChuniIosAudioMixer.formatMatchesCanonical(buffer.format, canonical: canonicalFormat) else {
      return false
    }

    guard ensureEngineRunning(),
          engine.isRunning,
          !voiceNodes.isEmpty else {
      return false
    }

    var node = voiceNodes[nextVoiceIndex]
    nextVoiceIndex = (nextVoiceIndex + 1) % voiceNodes.count

    if node.engine !== engine {
      reconnectGraphKeepingBuffers()
      guard ensureEngineRunning(),
            engine.isRunning,
            !voiceNodes.isEmpty else {
        return false
      }
      node = voiceNodes[0]
      nextVoiceIndex = voiceNodes.count > 1 ? 1 : 0
      guard node.engine === engine else {
        return false
      }
    }

    // Stop any previous tail cleanly before scheduling the next hit on this
    // round-robin voice to prevent pops, clicks, or stuck player timelines.
    if node.isPlaying {
      node.stop()
    }

    // Final invariant guard: `node.play()` throws an uncatchable Obj-C
    // NSInternalInconsistencyException if `engine.isRunning == false` or
    // `node.engine == nil`.
    guard engine.isRunning, node.engine === engine else {
      return false
    }

    node.volume = volume
    node.scheduleBuffer(buffer, at: nil, options: .interrupts, completionHandler: nil)
    node.play()
    return true
  }

  private func stopAllVoices() {
    for node in voiceNodes {
      if node.engine === engine && node.isPlaying {
        node.stop()
      }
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
    buffers.removeAll()
    nextVoiceIndex = 0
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
          let rawType = userInfo[AVAudioSession.interruptionTypeKey] as? UInt,
          let type = AVAudioSession.InterruptionType(rawValue: rawType) else {
      return
    }

    DispatchQueue.main.async { [weak self] in
      guard let self = self, !self.isDetached, self.isGraphConfigured else { return }
      switch type {
      case .began:
        self.isInterrupted = true
        self.stopAllVoices()
        if self.engine.isRunning {
          self.engine.pause()
        }
      case .ended:
        self.isInterrupted = false
        self.configureAudioSession(forcePreferences: false)
        _ = self.ensureEngineRunning()
      @unknown default:
        break
      }
    }
  }

  @objc private func handleAudioSessionRouteChange(_ notification: Notification) {
    guard let userInfo = notification.userInfo,
          let rawReason = userInfo[AVAudioSession.routeChangeReasonKey] as? UInt,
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
        if !self.engine.isRunning {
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

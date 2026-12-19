import Flutter
import Foundation
import QuartzCore
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private static let displayPerfChannelName = "chuniport/ios_display_perf"
  private static let defaultMinGameplayFps = 80

  private var proMotionLink: CADisplayLink?
  private var iosAudioMixer: ChuniIosAudioMixer?
  private var iosFilePicker: ChuniIosFilePicker?
  private var displayPerfChannel: FlutterMethodChannel?

  /// Scene-gated ProMotion state (OPT-7 / iOS-R7):
  /// Default `false` in title, song select, pause, and result screens so the
  /// 120 Hz display-link hint never idles in menus and causes thermal throttling.
  private var isInActiveGameplay: Bool = false
  private var isSceneForegroundActive: Bool = true
  private var preferredMinGameplayFps: Int = AppDelegate.defaultMinGameplayFps
  private var isPowerStateObserverRegistered: Bool = false

  deinit {
    if isPowerStateObserverRegistered {
      NotificationCenter.default.removeObserver(
        self,
        name: .NSProcessInfoPowerStateDidChange,
        object: nil
      )
      isPowerStateObserverRegistered = false
    }
    stopProMotionHint()
  }

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    registerPowerStateObserverIfNeeded()
    configureGameplayDisplay(for: application)
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  override func applicationDidBecomeActive(_ application: UIApplication) {
    super.applicationDidBecomeActive(application)
    handleSceneDidBecomeActive()
  }

  override func applicationWillResignActive(_ application: UIApplication) {
    handleSceneWillResignActive()
    super.applicationWillResignActive(application)
  }

  override func application(
    _ application: UIApplication,
    supportedInterfaceOrientationsFor window: UIWindow?
  ) -> UIInterfaceOrientationMask {
    return .landscape
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    registerPowerStateObserverIfNeeded()
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ChuniIosAudioMixer") {
      iosAudioMixer = ChuniIosAudioMixer.registerAndCreate(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ChuniIosFilePicker") {
      iosFilePicker = ChuniIosFilePicker.registerAndCreate(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ChuniIosDisplayPerf") {
      registerDisplayPerfChannel(with: registrar)
    }
  }

  private func registerDisplayPerfChannel(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: AppDelegate.displayPerfChannelName,
      binaryMessenger: registrar.messenger()
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      self.handleDisplayPerfMethodCall(call, result: result)
    }
    displayPerfChannel = channel
  }

  private func handleDisplayPerfMethodCall(
    _ call: FlutterMethodCall,
    result: @escaping FlutterResult
  ) {
    let work = { [weak self] in
      guard let self = self else {
        result(nil)
        return
      }
      switch call.method {
      case "setGameplayActive":
        let args = call.arguments as? [String: Any]
        let active: Bool
        if let boolVal = args?["active"] as? Bool {
          active = boolVal
        } else if let numVal = args?["active"] as? NSNumber {
          active = numVal.boolValue
        } else {
          active = false
        }

        let minFps: Int?
        if let rawMin = args?["minGameplayFps"] as? NSNumber,
           CFGetTypeID(rawMin) != CFBooleanGetTypeID() {
          minFps = Int(exactly: rawMin)
        } else {
          minFps = nil
        }

        self.setGameplayActive(active, minGameplayFps: minFps)
        result(nil)

      default:
        result(FlutterMethodNotImplemented)
      }
    }

    if Thread.isMainThread {
      work()
    } else {
      DispatchQueue.main.async(execute: work)
    }
  }

  func setGameplayActive(_ active: Bool, minGameplayFps: Int?) {
    isInActiveGameplay = active
    if let minFps = minGameplayFps {
      preferredMinGameplayFps = max(60, minFps)
    }
    syncProMotionHintWithGameplayState()
  }

  func handleSceneDidBecomeActive() {
    isSceneForegroundActive = true
    configureGameplayDisplay(for: UIApplication.shared)
    iosAudioMixer?.handleAppDidBecomeActive()
  }

  func handleSceneWillResignActive() {
    isSceneForegroundActive = false
    stopProMotionHint()
  }

  func configureGameplayDisplay(for application: UIApplication) {
    // Keep the screen awake during gameplay and chart calibration.
    application.isIdleTimerDisabled = true
    syncProMotionHintWithGameplayState()
  }

  private func registerPowerStateObserverIfNeeded() {
    guard !isPowerStateObserverRegistered else { return }
    isPowerStateObserverRegistered = true
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(handlePowerStateDidChange(_:)),
      name: .NSProcessInfoPowerStateDidChange,
      object: nil
    )
  }

  @objc private func handlePowerStateDidChange(_ notification: Notification) {
    // `.NSProcessInfoPowerStateDidChange` may fire on a background queue.
    DispatchQueue.main.async { [weak self] in
      self?.syncProMotionHintWithGameplayState()
    }
  }

  private func syncProMotionHintWithGameplayState() {
    if isInActiveGameplay && isSceneForegroundActive {
      startProMotionHintIfSupported()
    } else {
      stopProMotionHint()
    }
  }

  private func activeMaximumFramesPerSecond() -> Int {
    let windowScenes = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
    if let activeScreenMax = windowScenes
      .first(where: { $0.activationState == .foregroundActive })?
      .screen.maximumFramesPerSecond,
      activeScreenMax > 0
    {
      return max(60, activeScreenMax)
    }
    if let fallbackMax = windowScenes
      .map({ $0.screen.maximumFramesPerSecond })
      .max(),
      fallbackMax > 0
    {
      return max(60, fallbackMax)
    }
    return 60
  }

  private func effectiveMaximumFramesPerSecond() -> Int {
    let screenMaxFps = activeMaximumFramesPerSecond()
    if ProcessInfo.processInfo.isLowPowerModeEnabled {
      return 60
    }
    return max(60, screenMaxFps)
  }

  @available(iOS 15.0, *)
  private func makeSafeFrameRateRange(
    maxFps: Int,
    preferredMinFps: Int
  ) -> CAFrameRateRange {
    let safeMaxFps = max(60, maxFps)
    let clampedMin = Float(min(max(60, preferredMinFps), safeMaxFps))
    let clampedMax = Float(safeMaxFps)
    let preferred = Float(min(safeMaxFps, 120))
    let clampedPreferred = max(clampedMin, min(preferred, clampedMax))
    return CAFrameRateRange(
      minimum: clampedMin,
      maximum: clampedMax,
      preferred: clampedPreferred
    )
  }

  func startProMotionHintIfSupported() {
    guard isInActiveGameplay && isSceneForegroundActive else {
      stopProMotionHint()
      return
    }

    let maxFps = effectiveMaximumFramesPerSecond()
    guard maxFps > 60 else {
      stopProMotionHint()
      return
    }

    let link: CADisplayLink
    if let existing = proMotionLink {
      link = existing
    } else {
      let created = CADisplayLink(target: self, selector: #selector(handleProMotionTick))
      created.add(to: .main, forMode: .common)
      proMotionLink = created
      link = created
    }

    if #available(iOS 15.0, *) {
      link.preferredFrameRateRange = makeSafeFrameRateRange(
        maxFps: maxFps,
        preferredMinFps: preferredMinGameplayFps
      )
    } else {
      link.preferredFramesPerSecond = min(maxFps, 120)
    }
    link.isPaused = false
  }

  func stopProMotionHint() {
    proMotionLink?.invalidate()
    proMotionLink = nil
  }

  @objc private func handleProMotionTick() {
    // Intentionally empty: keeps ProMotion refresh rate hints active only during gameplay.
  }
}

/// Custom root `FlutterViewController` that defers all system edge gestures
/// (iPadOS Dock, iPhone Home Bar, Control Center / Notification Center) so
/// rapid bottom-edge rhythm taps require a deliberate double-swipe.
@objc(ChuniFlutterViewController)
final class ChuniFlutterViewController: FlutterViewController {
  override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge {
    return .all
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
  }
}

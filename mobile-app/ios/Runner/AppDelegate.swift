import Flutter
import QuartzCore
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var proMotionLink: CADisplayLink?
  private var iosAudioMixer: ChuniIosAudioMixer?
  private var iosFilePicker: ChuniIosFilePicker?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    configureGameplayDisplay(for: application)
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  override func applicationDidBecomeActive(_ application: UIApplication) {
    super.applicationDidBecomeActive(application)
    configureGameplayDisplay(for: application)
    iosAudioMixer?.handleAppDidBecomeActive()
  }

  override func applicationWillResignActive(_ application: UIApplication) {
    stopProMotionHint()
    super.applicationWillResignActive(application)
  }

  override func application(
    _ application: UIApplication,
    supportedInterfaceOrientationsFor window: UIWindow?
  ) -> UIInterfaceOrientationMask {
    return .landscape
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ChuniIosAudioMixer") {
      iosAudioMixer = ChuniIosAudioMixer.registerAndCreate(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ChuniIosFilePicker") {
      iosFilePicker = ChuniIosFilePicker.registerAndCreate(with: registrar)
    }
  }

  func handleSceneDidBecomeActive() {
    configureGameplayDisplay(for: UIApplication.shared)
    iosAudioMixer?.handleAppDidBecomeActive()
  }

  func configureGameplayDisplay(for application: UIApplication) {
    // Keep the screen awake during gameplay and chart calibration.
    application.isIdleTimerDisabled = true
    startProMotionHintIfSupported()
  }

  private func activeMaximumFramesPerSecond() -> Int {
    let sceneMax = UIApplication.shared.connectedScenes
      .compactMap { ($0 as? UIWindowScene)?.screen.maximumFramesPerSecond }
      .max()
    if let sceneMax = sceneMax, sceneMax > 0 {
      return sceneMax
    }
    return 60
  }

  func startProMotionHintIfSupported() {
    let maxFps = activeMaximumFramesPerSecond()
    guard maxFps > 60 else { return }

    if proMotionLink != nil {
      proMotionLink?.isPaused = false
      return
    }

    let link = CADisplayLink(target: self, selector: #selector(handleProMotionTick))
    if #available(iOS 15.0, *) {
      let preferred = Float(min(maxFps, 120))
      link.preferredFrameRateRange = CAFrameRateRange(
        minimum: 60.0,
        maximum: Float(maxFps),
        preferred: preferred
      )
    } else {
      link.preferredFramesPerSecond = min(maxFps, 120)
    }
    link.add(to: .main, forMode: .common)
    proMotionLink = link
  }

  func stopProMotionHint() {
    proMotionLink?.invalidate()
    proMotionLink = nil
  }

  @objc private func handleProMotionTick() {
    // Intentionally empty: keeps ProMotion refresh rate hints active while in foreground.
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

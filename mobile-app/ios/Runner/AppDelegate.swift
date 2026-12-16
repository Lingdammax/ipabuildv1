import Flutter
import QuartzCore
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var proMotionLink: CADisplayLink?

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
  }

  func configureGameplayDisplay(for application: UIApplication) {
    // Keep the screen awake during gameplay and chart calibration.
    application.isIdleTimerDisabled = true
    startProMotionHintIfSupported()
  }

  func startProMotionHintIfSupported() {
    let maxFps = UIScreen.main.maximumFramesPerSecond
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

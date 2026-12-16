import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func sceneDidBecomeActive(_ scene: UIScene) {
    super.sceneDidBecomeActive(scene)
    UIApplication.shared.isIdleTimerDisabled = true
    if let appDelegate = UIApplication.shared.delegate as? AppDelegate {
      appDelegate.startProMotionHintIfSupported()
    }
  }

  override func sceneWillResignActive(_ scene: UIScene) {
    if let appDelegate = UIApplication.shared.delegate as? AppDelegate {
      appDelegate.stopProMotionHint()
    }
    super.sceneWillResignActive(scene)
  }
}

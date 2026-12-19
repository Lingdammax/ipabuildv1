import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func sceneDidBecomeActive(_ scene: UIScene) {
    super.sceneDidBecomeActive(scene)
    UIApplication.shared.isIdleTimerDisabled = true
    window?.rootViewController?.setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
    if let appDelegate = UIApplication.shared.delegate as? AppDelegate {
      // Only resumes the ProMotion CADisplayLink when `isInActiveGameplay == true`.
      appDelegate.handleSceneDidBecomeActive()
    }
  }

  override func sceneWillResignActive(_ scene: UIScene) {
    if let appDelegate = UIApplication.shared.delegate as? AppDelegate {
      appDelegate.handleSceneWillResignActive()
    }
    super.sceneWillResignActive(scene)
  }
}

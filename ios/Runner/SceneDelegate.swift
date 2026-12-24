import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func scene(
    _ scene: UIScene, willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    if connectionOptions.shortcutItem?.type == "vayu.toggle" {
      (UIApplication.shared.delegate as? AppDelegate)?.requestQuick()
    }
  }

  override func windowScene(
    _ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
    completionHandler: @escaping (Bool) -> Void
  ) {
    guard shortcutItem.type == "vayu.toggle" else {
      completionHandler(false)
      return
    }
    (UIApplication.shared.delegate as? AppDelegate)?.requestQuick()
    completionHandler(true)
  }
}

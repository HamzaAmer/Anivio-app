import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  private var tabShellModel: NativeTabShellModel?
  private var tabShellChannel: FlutterMethodChannel?

  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    // Flutter's own scene setup first: engine, window and the
    // FlutterViewController as root, deep-link handling included.
    super.scene(scene, willConnectTo: session, options: connectionOptions)

    // Genuine native tab shell, iOS 26+ only. Older iOS keeps the
    // Flutter root and the drawn capsule exactly as approved.
    guard #available(iOS 26.0, *),
      let windowScene = scene as? UIWindowScene,
      let window = windowScene.windows.first,
      let flutterViewController =
        window.rootViewController as? FlutterViewController
    else { return }

    let model = NativeTabShellModel()
    model.flutterViewController = flutterViewController
    tabShellModel = model

    let channel = FlutterMethodChannel(
      name: "anivio/native-tab-shell",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    tabShellChannel = channel
    model.onSelect = { [weak channel] index in
      channel?.invokeMethod("onSelect", arguments: index)
    }
    channel.setMethodCallHandler { [weak model] call, result in
      switch call.method {
      case "setState":
        let args = call.arguments as? [String: Any] ?? [:]
        model?.setState(
          visible: args["visible"] as? Bool ?? false,
          index: args["index"] as? Int ?? 0,
          dark: args["dark"] as? Bool ?? true
        )
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    let hosting = NativeTabShellHostingController(model: model)
    hosting.addChild(flutterViewController)
    window.rootViewController = hosting
    flutterViewController.didMove(toParent: hosting)
  }
}

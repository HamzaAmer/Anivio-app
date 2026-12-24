import Flutter
import UIKit

/// Apple's own UISwitch (iOS 26 renders it in Liquid Glass), embedded as
/// a platform view so every toggle in Anivio is the real system control,
/// not a drawn imitation. Dart falls back to the drawn switch elsewhere.
final class NativeSwitchPlatformView: NSObject, FlutterPlatformView {
  private let container: UIView
  private let toggle: UISwitch
  private let channel: FlutterMethodChannel

  init(frame: CGRect, viewId: Int64, args: Any?, messenger: FlutterBinaryMessenger) {
    let params = args as? [String: Any] ?? [:]
    channel = FlutterMethodChannel(
      name: "anivio/native-switch/\(viewId)", binaryMessenger: messenger)
    container = UIView(frame: frame)
    container.backgroundColor = .clear
    toggle = UISwitch()
    toggle.isOn = params["value"] as? Bool ?? false
    toggle.isEnabled = params["enabled"] as? Bool ?? true
    toggle.onTintColor = UIColor(red: 0.882, green: 0.114, blue: 0.282, alpha: 1)
    if let label = params["label"] as? String { toggle.accessibilityLabel = label }
    super.init()
    toggle.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(toggle)
    NSLayoutConstraint.activate([
      toggle.centerXAnchor.constraint(equalTo: container.centerXAnchor),
      toggle.centerYAnchor.constraint(equalTo: container.centerYAnchor),
    ])
    toggle.addTarget(self, action: #selector(changed), for: .valueChanged)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(nil); return }
      if call.method == "setValue", let p = call.arguments as? [String: Any] {
        DispatchQueue.main.async {
          if let v = p["value"] as? Bool, v != self.toggle.isOn {
            self.toggle.setOn(v, animated: true)
          }
          if let e = p["enabled"] as? Bool { self.toggle.isEnabled = e }
        }
      }
      result(nil)
    }
  }

  @objc private func changed() {
    channel.invokeMethod("onChanged", arguments: toggle.isOn)
  }

  func view() -> UIView { container }
}

final class NativeSwitchFactory: NSObject, FlutterPlatformViewFactory {
  private let messenger: FlutterBinaryMessenger
  init(messenger: FlutterBinaryMessenger) {
    self.messenger = messenger
    super.init()
  }
  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }
  func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?)
    -> FlutterPlatformView
  {
    NativeSwitchPlatformView(frame: frame, viewId: viewId, args: args, messenger: messenger)
  }
}

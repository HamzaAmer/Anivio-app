import Flutter
import SwiftUI
import UIKit

/// Apple's own switch. On iOS 26 a SwiftUI Toggle renders the Liquid
/// Glass thumb that magnifies while dragging — a plain UISwitch embedded
/// in a platform view only toggled on a hard press and showed no lens
/// animation (Hamza's verdict). Older iOS keeps UISwitch.
final class NativeSwitchModel: ObservableObject {
  @Published var isOn: Bool
  @Published var enabled: Bool
  @Published var dark: Bool
  var label: String?
  var onChanged: ((Bool) -> Void)?
  init(isOn: Bool, enabled: Bool, label: String?, dark: Bool) {
    self.isOn = isOn
    self.enabled = enabled
    self.label = label
    self.dark = dark
  }
}

@available(iOS 26.0, *)
struct NativeGlassSwitchView: View {
  @ObservedObject var model: NativeSwitchModel
  var body: some View {
    Toggle("", isOn: Binding(
      get: { model.isOn },
      set: { v in
        model.isOn = v
        model.onChanged?(v)
      }
    ))
    .labelsHidden()
    .toggleStyle(.switch)
    // Regular control size: .mini squashed the iOS 26 glass switch
    // to half height inside its 51x44 frame (addons/downloads,
    // Hamza 2026-12-27). Regular is Apple's 51x31 track.
    .fixedSize()
    .tint(Color(red: 0.882, green: 0.114, blue: 0.282))
    .disabled(!model.enabled)
    .accessibilityLabel(model.label ?? "")
    // App appearance, not the system's: an in-app theme flip must
    // re-scheme the off-track/thumb without remounting the switch.
    .preferredColorScheme(model.dark ? .dark : .light)
    .frame(width: 51, height: 44)
  }
}

final class NativeSwitchPlatformView: NSObject, FlutterPlatformView {
  private let container: UIView
  private let model: NativeSwitchModel
  private let channel: FlutterMethodChannel
  private var toggle: UISwitch?
  private var hosting: UIViewController?

  init(frame: CGRect, viewId: Int64, args: Any?, messenger: FlutterBinaryMessenger) {
    let params = args as? [String: Any] ?? [:]
    model = NativeSwitchModel(
      isOn: params["value"] as? Bool ?? false,
      enabled: params["enabled"] as? Bool ?? true,
      label: params["label"] as? String,
      dark: params["dark"] as? Bool ?? true
    )
    channel = FlutterMethodChannel(
      name: "anivio/native-switch/\(viewId)", binaryMessenger: messenger)
    container = UIView(frame: frame)
    container.backgroundColor = .clear
    container.isOpaque = false
    container.clipsToBounds = false // lens magnifies past bounds while dragging
    super.init()
    model.onChanged = { [weak self] v in
      self?.channel.invokeMethod("onChanged", arguments: v)
    }
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(nil); return }
      if call.method == "setHidden" {
        self.container.isHidden = call.arguments as? Bool ?? false
      } else if call.method == "setValue", let p = call.arguments as? [String: Any] {
        if let v = p["value"] as? Bool, v != self.model.isOn {
          withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            self.model.isOn = v
          }
          self.toggle?.setOn(v, animated: true)
        }
        if let e = p["enabled"] as? Bool {
          self.model.enabled = e
          self.toggle?.isEnabled = e
        }
        if let d = p["dark"] as? Bool {
          self.model.dark = d
          self.toggle?.overrideUserInterfaceStyle = d ? .dark : .light
          self.container.overrideUserInterfaceStyle = d ? .dark : .light
        }
      }
      result(nil)
    }

    if #available(iOS 26.0, *) {
      let host = UIHostingController(rootView: NativeGlassSwitchView(model: model))
      host.view.backgroundColor = .clear
      host.view.isOpaque = false
      host.view.clipsToBounds = false
      host.view.translatesAutoresizingMaskIntoConstraints = false
      container.addSubview(host.view)
      NSLayoutConstraint.activate([
        host.view.centerXAnchor.constraint(equalTo: container.centerXAnchor),
        host.view.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        host.view.widthAnchor.constraint(equalToConstant: 51),
        host.view.heightAnchor.constraint(equalToConstant: 44),
      ])
      hosting = host
    } else {
      let t = UISwitch()
      t.isOn = model.isOn
      t.isEnabled = model.enabled
      t.onTintColor = UIColor(red: 0.882, green: 0.114, blue: 0.282, alpha: 1)
      t.overrideUserInterfaceStyle = model.dark ? .dark : .light
      if let label = model.label { t.accessibilityLabel = label }
      t.translatesAutoresizingMaskIntoConstraints = false
      container.addSubview(t)
      NSLayoutConstraint.activate([
        t.centerXAnchor.constraint(equalTo: container.centerXAnchor),
        t.centerYAnchor.constraint(equalTo: container.centerYAnchor),
      ])
      t.addTarget(self, action: #selector(changed), for: .valueChanged)
      toggle = t
    }
  }

  @objc private func changed() {
    guard let toggle else { return }
    model.isOn = toggle.isOn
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

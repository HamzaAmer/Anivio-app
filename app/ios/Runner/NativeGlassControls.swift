import Flutter
import UIKit

/// Apple's own glass UIButton as a platform view (iOS 26): the system
/// draws the Liquid Glass capsule, press magnification and refraction.
/// Dart mounts it only when Liquid Glass is on and support was
/// reported; everywhere else the drawn chip/button stays as approved.
/// Selected/prominent uses prominentGlass tinted crimson.
final class NativeGlassButtonPlatformView: NSObject, FlutterPlatformView {
  private let button: UIButton
  private let channel: FlutterMethodChannel

  init(frame: CGRect, viewId: Int64, args: Any?, messenger: FlutterBinaryMessenger) {
    button = UIButton(frame: frame)
    channel = FlutterMethodChannel(
      name: "anivio/native-glass-button/\(viewId)", binaryMessenger: messenger)
    super.init()
    button.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    button.addTarget(self, action: #selector(tapped), for: .touchUpInside)
    channel.setMethodCallHandler { [weak self] call, result in
      // Synchronous: method handlers already run on the main
      // thread; async here painted one stale frame over new
      // Flutter content (the overlap ghost).
      if call.method == "setHidden" {
        self?.button.isHidden = call.arguments as? Bool ?? false
      } else if call.method == "setState", let p = call.arguments as? [String: Any] {
        self?.apply(p)
      }
      result(nil)
    }
    apply(args as? [String: Any] ?? [:])
  }

  deinit { channel.setMethodCallHandler(nil) }
  func view() -> UIView { button }

  @objc private func tapped() { channel.invokeMethod("onTap", arguments: nil) }

  private func apply(_ p: [String: Any]) {
    let title = p["title"] as? String
    let symbol = p["symbol"] as? String
    let selected = p["selected"] as? Bool ?? false
    let prominent = p["prominent"] as? Bool ?? false
    let dark = p["dark"] as? Bool ?? true
    let fontSize = CGFloat(p["fontSize"] as? Double ?? 13.5)
    let radius = CGFloat(p["radius"] as? Double ?? 22)
    button.isEnabled = p["enabled"] as? Bool ?? true
    button.alpha = button.isEnabled ? 1 : 0.4
    button.overrideUserInterfaceStyle = dark ? .dark : .light
    button.accessibilityLabel = p["label"] as? String ?? title

    let crimson = UIColor(red: 0.882, green: 0.114, blue: 0.282, alpha: 1)
    var config: UIButton.Configuration
    if #available(iOS 26.0, *) {
      config = (selected || prominent)
        ? .prominentGlass() : .glass()
    } else {
      config = .filled()
    }
    config.cornerStyle = .capsule
    config.background.cornerRadius = radius
    if selected || prominent {
      // Translucent crimson tint, not opaque: a solid base colour
      // killed the glass material and read as a flat drawn pill
      // (hero «شاهد الآن», Hamza 2026-12-27). The tint must let
      // Apple's glass show through. In light appearance 0.62 over
      // the pale background washed to pink and the white title
      // lost contrast, so light takes a near-opaque crimson —
      // still tinted glass, not a flat fill.
      config.baseBackgroundColor =
        crimson.withAlphaComponent(dark ? 0.62 : 0.92)
      config.baseForegroundColor = .white
    } else {
      // Faint tint so the neutral glass reads translucent over dark
      // artwork instead of milky grey («مكتبتي» hero button).
      config.baseBackgroundColor = dark
        ? UIColor.white.withAlphaComponent(0.10)
        : UIColor.black.withAlphaComponent(0.05)
      config.baseForegroundColor = dark
        ? UIColor(red: 0.851, green: 0.827, blue: 0.863, alpha: 1)
        : UIColor(red: 0.227, green: 0.208, blue: 0.239, alpha: 1)
    }
    config.title = title
    config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer {
      var attrs = $0
      attrs.font = .systemFont(ofSize: fontSize, weight: .bold)
      return attrs
    }
    if let symbol, let image = UIImage(systemName: symbol) {
      config.image = image
      config.preferredSymbolConfigurationForImage =
        UIImage.SymbolConfiguration(pointSize: fontSize + 3, weight: .semibold)
      config.imagePadding = title == nil ? 0 : 8
      config.imagePlacement = .trailing
    }
    config.contentInsets = NSDirectionalEdgeInsets(
      top: 0, leading: 16, bottom: 0, trailing: 16)
    button.configuration = config
  }
}

final class NativeGlassButtonFactory: NSObject, FlutterPlatformViewFactory {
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
    NativeGlassButtonPlatformView(
      frame: frame, viewId: viewId, args: args, messenger: messenger)
  }
}

/// Apple's own UISlider (iOS 26 glass thumb) as a platform view.
final class NativeGlassSliderPlatformView: NSObject, FlutterPlatformView {
  private let slider: UISlider
  private let channel: FlutterMethodChannel
  private var dragging = false

  init(frame: CGRect, viewId: Int64, args: Any?, messenger: FlutterBinaryMessenger) {
    slider = UISlider(frame: frame)
    channel = FlutterMethodChannel(
      name: "anivio/native-glass-slider/\(viewId)", binaryMessenger: messenger)
    super.init()
    slider.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    slider.minimumValue = 0
    slider.maximumValue = 1
    slider.minimumTrackTintColor =
      UIColor(red: 0.882, green: 0.114, blue: 0.282, alpha: 1)
    // The unfilled track must stay visible on the dark reader/player
    // sheets: the system default maximum track is near-invisible
    // there, so the slider read as a thumb floating on nothing.
    // White at 0.38 (>= 0.35, same floor as the drawn track).
    slider.maximumTrackTintColor = UIColor.white.withAlphaComponent(0.38)
    slider.addTarget(self, action: #selector(changed), for: .valueChanged)
    slider.addTarget(self, action: #selector(down), for: .touchDown)
    slider.addTarget(
      self, action: #selector(up),
      for: [.touchUpInside, .touchUpOutside, .touchCancel])
    channel.setMethodCallHandler { [weak self] call, result in
      if call.method == "setHidden" {
        self?.slider.isHidden = call.arguments as? Bool ?? false
      } else if call.method == "setDark", let dark = call.arguments as? Bool {
        self?.applyDark(dark)
      } else if call.method == "setValue", let v = call.arguments as? Double {
        guard let self, !self.dragging else { result(nil); return }
        self.slider.value = Float(min(max(v, 0), 1))
      }
      result(nil)
    }
    let params = args as? [String: Any] ?? [:]
    applyDark(params["dark"] as? Bool ?? true)
    slider.semanticContentAttribute =
      (params["rtl"] as? Bool ?? true) ? .forceRightToLeft : .forceLeftToRight
    if let v = params["value"] as? Double {
      slider.value = Float(min(max(v, 0), 1))
    }
  }

  deinit { channel.setMethodCallHandler(nil) }
  func view() -> UIView { slider }

  /// App appearance, not the system's: without the override the
  /// thumb/track kept the system scheme after an in-app theme flip.
  /// The unfilled track is explicit so it stays visible on the
  /// light background instead of the system's near-white grey.
  private func applyDark(_ dark: Bool) {
    slider.overrideUserInterfaceStyle = dark ? .dark : .light
    slider.maximumTrackTintColor = dark
      ? UIColor.white.withAlphaComponent(0.28)
      : UIColor.black.withAlphaComponent(0.20)
  }

  @objc private func down() {
    dragging = true
    channel.invokeMethod("onStart", arguments: Double(slider.value))
  }
  @objc private func changed() {
    channel.invokeMethod("onChanged", arguments: Double(slider.value))
  }
  @objc private func up() {
    dragging = false
    channel.invokeMethod("onEnd", arguments: Double(slider.value))
  }
}

final class NativeGlassSliderFactory: NSObject, FlutterPlatformViewFactory {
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
    NativeGlassSliderPlatformView(
      frame: frame, viewId: viewId, args: args, messenger: messenger)
  }
}

/// Apple's own UISearchTextField (iOS 26 Liquid Glass search field).
/// Dart mounts it only with Liquid Glass on; the drawn search bar
/// stays everywhere else. Text syncs both ways over the channel.
final class NativeSearchFieldPlatformView: NSObject, FlutterPlatformView,
  UITextFieldDelegate
{
  private let field: UISearchTextField
  private let channel: FlutterMethodChannel

  init(frame: CGRect, viewId: Int64, args: Any?, messenger: FlutterBinaryMessenger) {
    field = UISearchTextField(frame: frame)
    channel = FlutterMethodChannel(
      name: "anivio/native-search-field/\(viewId)", binaryMessenger: messenger)
    super.init()
    let params = args as? [String: Any] ?? [:]
    field.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    field.delegate = self
    field.placeholder = params["hint"] as? String
    field.text = params["text"] as? String
    field.returnKeyType = .search
    field.autocorrectionType = .no
    field.tintColor = UIColor(red: 0.882, green: 0.114, blue: 0.282, alpha: 1)
    field.overrideUserInterfaceStyle =
      (params["dark"] as? Bool ?? true) ? .dark : .light
    field.semanticContentAttribute = .forceRightToLeft
    field.textAlignment = .right
    field.font = .systemFont(ofSize: 15.5, weight: .medium)
    field.addTarget(self, action: #selector(changed), for: .editingChanged)
    channel.setMethodCallHandler { [weak self] call, result in
      if call.method == "setHidden" {
        self?.field.isHidden = call.arguments as? Bool ?? false
      } else if call.method == "setDark", let dark = call.arguments as? Bool {
        // Theme flip while mounted: creation params alone left the
        // field in the old appearance until it remounted.
        self?.field.overrideUserInterfaceStyle = dark ? .dark : .light
      } else if call.method == "setText", let v = call.arguments as? String {
        guard let self, self.field.text != v else { result(nil); return }
        self.field.text = v
      }
      result(nil)
    }
  }

  deinit { channel.setMethodCallHandler(nil) }
  func view() -> UIView { field }

  @objc private func changed() {
    channel.invokeMethod("onChanged", arguments: field.text ?? "")
  }

  func textFieldShouldReturn(_ textField: UITextField) -> Bool {
    channel.invokeMethod("onSubmitted", arguments: field.text ?? "")
    textField.resignFirstResponder()
    return true
  }
}

final class NativeSearchFieldFactory: NSObject, FlutterPlatformViewFactory {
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
    NativeSearchFieldPlatformView(
      frame: frame, viewId: viewId, args: args, messenger: messenger)
  }
}

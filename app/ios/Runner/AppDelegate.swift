import Flutter
import Speech
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    // The search screen's voice layer only listens when this device can
    // recognise speech locally; it never falls back to Apple's servers.
    let channel = FlutterMethodChannel(
      name: "anivio/voice",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "onDeviceAvailable":
        if #available(iOS 13.0, *) {
          let locale = Locale(identifier: Locale.preferredLanguages.first ?? "ar-SA")
          result(SFSpeechRecognizer(locale: locale)?.supportsOnDeviceRecognition ?? false)
        } else {
          result(false)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    // Native Apple Liquid Glass tab bar (iOS 26+). Dart asks first and
    // keeps the drawn capsule everywhere else.
    let glass = FlutterMethodChannel(
      name: "anivio/native-glass",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    glass.setMethodCallHandler { call, result in
      switch call.method {
      case "isSupported":
        if #available(iOS 26.0, *) { result(true) } else { result(false) }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    engineBridge.applicationRegistrar.register(
      NativeGlassTabBarFactory(
        messenger: engineBridge.applicationRegistrar.messenger()
      ),
      withId: "anivio/native-glass-tab-bar"
    )
    // Apple SF Symbols rendered by the system for AnivioIcon (iOS only;
    // Android keeps the drawn icons). Returns PNG bytes, tinted.
    let symbols = FlutterMethodChannel(
      name: "anivio/sf-symbol",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    symbols.setMethodCallHandler { call, result in
      guard call.method == "render",
            let args = call.arguments as? [String: Any],
            let name = args["name"] as? String
      else { result(FlutterMethodNotImplemented); return }
      let size = CGFloat(args["size"] as? Double ?? 20)
      let argb = UInt32(truncatingIfNeeded: args["argb"] as? Int ?? 0)
      let color = UIColor(
        red: CGFloat((argb >> 16) & 0xFF) / 255,
        green: CGFloat((argb >> 8) & 0xFF) / 255,
        blue: CGFloat(argb & 0xFF) / 255,
        alpha: CGFloat((argb >> 24) & 0xFF) / 255
      )
      let config = UIImage.SymbolConfiguration(
        pointSize: size, weight: .semibold
      )
      guard let image = UIImage(systemName: name, withConfiguration: config)?
        .withTintColor(color, renderingMode: .alwaysOriginal)
      else { result(nil); return }
      // Render at 3x into a square canvas so every icon occupies the
      // same box the drawn icons did.
      let canvas = CGSize(width: size, height: size)
      let renderer = UIGraphicsImageRenderer(
        size: canvas,
        format: {
          let f = UIGraphicsImageRendererFormat()
          f.scale = 3
          f.opaque = false
          return f
        }()
      )
      let png = renderer.pngData { _ in
        let imgSize = image.size
        let scale = min(canvas.width / imgSize.width,
                        canvas.height / imgSize.height)
        let drawn = CGSize(width: imgSize.width * scale,
                           height: imgSize.height * scale)
        image.draw(in: CGRect(
          x: (canvas.width - drawn.width) / 2,
          y: (canvas.height - drawn.height) / 2,
          width: drawn.width, height: drawn.height
        ))
      }
      result(FlutterStandardTypedData(bytes: png))
    }
    engineBridge.applicationRegistrar.register(
      NativeGlassSurfaceFactory(
        messenger: engineBridge.applicationRegistrar.messenger()),
      withId: "anivio/native-glass-surface"
    )
    engineBridge.applicationRegistrar.register(
      NativeSwitchFactory(messenger: engineBridge.applicationRegistrar.messenger()),
      withId: "anivio/native-switch"
    )
    // Apple's own UISegmentedControl (iOS 26 Liquid Glass lens) for
    // the details tabs and the notifications filter. Dart mounts it
    // only with Liquid Glass on; everywhere else the drawn capsule
    // stays exactly as approved.
    engineBridge.applicationRegistrar.register(
      NativeSegmentedControlFactory(
        messenger: engineBridge.applicationRegistrar.messenger()),
      withId: "anivio/native-segmented-control"
    )
    // Apple's own glass UIButton/UISlider (iOS 26) for chips, buttons
    // and sliders. Dart mounts them only with Liquid Glass on.
    engineBridge.applicationRegistrar.register(
      NativeGlassButtonFactory(
        messenger: engineBridge.applicationRegistrar.messenger()),
      withId: "anivio/native-glass-button"
    )
    engineBridge.applicationRegistrar.register(
      NativeGlassSliderFactory(
        messenger: engineBridge.applicationRegistrar.messenger()),
      withId: "anivio/native-glass-slider"
    )
    engineBridge.applicationRegistrar.register(
      NativeSearchFieldFactory(
        messenger: engineBridge.applicationRegistrar.messenger()),
      withId: "anivio/native-search-field"
    )

    // The storage screen's usage card. attributesOfFileSystem on the home
    // path reports the data volume's size and free space in bytes, with no
    // permission and no iCloud accounting.
    let storage = FlutterMethodChannel(
      name: "anivio/storage",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    storage.setMethodCallHandler { call, result in
      switch call.method {
      case "usage":
        if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory()),
           let total = attrs[.systemSize] as? NSNumber,
           let free = attrs[.systemFreeSize] as? NSNumber {
          result(["total": total.int64Value, "free": free.int64Value])
        } else {
          result(FlutterError(code: "unavailable", message: "no file system attributes", details: nil))
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

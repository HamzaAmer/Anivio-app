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

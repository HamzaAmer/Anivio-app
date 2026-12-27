import Flutter
import SwiftUI
import UIKit

/// Apple's Liquid Glass as a plain background surface (iOS 26+), embedded
/// in Flutter as a platform view behind the Flutter content: sheets,
/// reader/player chrome, search, Mia bars and every AnivioSurface paint
/// the system's own material instead of a drawn frost. Dart only mounts
/// it when the Liquid Glass setting is on and the OS reports support;
/// everywhere else the drawn surfaces remain the fallback.
///
/// Appearance rides a channel (`setDark`), not a remount: a theme flip
/// re-schemes the mounted surface in place, so no platform view is
/// torn down/recreated under live content (the remount ghost class).
final class NativeGlassSurfaceModel: ObservableObject {
  @Published var dark: Bool
  let radius: CGFloat
  let crimson: Bool
  let interactive: Bool
  init(radius: CGFloat, dark: Bool, crimson: Bool, interactive: Bool) {
    self.radius = radius
    self.dark = dark
    self.crimson = crimson
    self.interactive = interactive
  }
}

@available(iOS 26.0, *)
private struct NativeGlassSurfaceView: View {
  @ObservedObject var model: NativeGlassSurfaceModel

  var body: some View {
    let tint: Color? = model.crimson
      ? Color(red: 0.882, green: 0.114, blue: 0.282).opacity(0.55)
      : model.dark ? Color.black.opacity(0.35) : Color.white.opacity(0.18)
    let glass: Glass = model.interactive
      ? .regular.tint(tint).interactive()
      : .regular.tint(tint)
    Color.clear
      .glassEffect(glass, in: .rect(cornerRadius: model.radius))
      .preferredColorScheme(model.dark ? .dark : .light)
  }
}

final class NativeGlassSurfacePlatformView: NSObject, FlutterPlatformView {
  private let container: UIView
  private let model: NativeGlassSurfaceModel
  private let channel: FlutterMethodChannel
  private var hosting: UIViewController?

  init(
    frame: CGRect, viewId: Int64, args: Any?,
    messenger: FlutterBinaryMessenger
  ) {
    let params = args as? [String: Any] ?? [:]
    model = NativeGlassSurfaceModel(
      radius: CGFloat(params["radius"] as? Double ?? 22),
      dark: params["dark"] as? Bool ?? true,
      crimson: params["crimson"] as? Bool ?? false,
      interactive: params["interactive"] as? Bool ?? false
    )
    channel = FlutterMethodChannel(
      name: "anivio/native-glass-surface/\(viewId)",
      binaryMessenger: messenger)
    container = UIView(frame: frame)
    container.backgroundColor = .clear
    container.isUserInteractionEnabled = false
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      if call.method == "setDark", let dark = call.arguments as? Bool {
        self?.model.dark = dark
        self?.container.overrideUserInterfaceStyle = dark ? .dark : .light
      }
      result(nil)
    }

    if #available(iOS 26.0, *) {
      let host = UIHostingController(
        rootView: NativeGlassSurfaceView(model: model)
      )
      host.view.backgroundColor = .clear
      host.view.isUserInteractionEnabled = false
      host.view.translatesAutoresizingMaskIntoConstraints = false
      container.addSubview(host.view)
      NSLayoutConstraint.activate([
        host.view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
        host.view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        host.view.topAnchor.constraint(equalTo: container.topAnchor),
        host.view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
      ])
      hosting = host
    }
  }

  deinit { channel.setMethodCallHandler(nil) }

  func view() -> UIView { container }
}

final class NativeGlassSurfaceFactory: NSObject, FlutterPlatformViewFactory {
  private let messenger: FlutterBinaryMessenger
  init(messenger: FlutterBinaryMessenger) {
    self.messenger = messenger
    super.init()
  }
  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }

  func create(
    withFrame frame: CGRect,
    viewIdentifier viewId: Int64,
    arguments args: Any?
  ) -> FlutterPlatformView {
    NativeGlassSurfacePlatformView(
      frame: frame, viewId: viewId, args: args, messenger: messenger)
  }
}

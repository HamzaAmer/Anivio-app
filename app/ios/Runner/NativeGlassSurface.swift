import Flutter
import SwiftUI
import UIKit

/// Apple's Liquid Glass as a plain background surface (iOS 26+), embedded
/// in Flutter as a platform view behind the Flutter content: sheets,
/// reader/player chrome, search, Mia bars and every AnivioSurface paint
/// the system's own material instead of a drawn frost. Dart only mounts
/// it when the Liquid Glass setting is on and the OS reports support;
/// everywhere else the drawn surfaces remain the fallback.
@available(iOS 26.0, *)
private struct NativeGlassSurfaceView: View {
  let radius: CGFloat
  let dark: Bool
  let crimson: Bool
  let interactive: Bool

  var body: some View {
    let tint: Color? = crimson
      ? Color(red: 0.882, green: 0.114, blue: 0.282).opacity(0.55) // #E11D48
      : nil
    let glass: Glass = interactive
      ? .regular.tint(tint).interactive()
      : .regular.tint(tint)
    Color.clear
      .glassEffect(glass, in: .rect(cornerRadius: radius))
      .preferredColorScheme(dark ? .dark : .light)
  }
}

final class NativeGlassSurfacePlatformView: NSObject, FlutterPlatformView {
  private let container: UIView
  private var hosting: UIViewController?

  init(frame: CGRect, viewId: Int64, args: Any?) {
    let params = args as? [String: Any] ?? [:]
    container = UIView(frame: frame)
    container.backgroundColor = .clear
    container.isUserInteractionEnabled = false
    super.init()

    if #available(iOS 26.0, *) {
      let host = UIHostingController(
        rootView: NativeGlassSurfaceView(
          radius: CGFloat(params["radius"] as? Double ?? 22),
          dark: params["dark"] as? Bool ?? true,
          crimson: params["crimson"] as? Bool ?? false,
          interactive: params["interactive"] as? Bool ?? false
        )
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

  func view() -> UIView { container }
}

final class NativeGlassSurfaceFactory: NSObject, FlutterPlatformViewFactory {
  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }

  func create(
    withFrame frame: CGRect,
    viewIdentifier viewId: Int64,
    arguments args: Any?
  ) -> FlutterPlatformView {
    NativeGlassSurfacePlatformView(frame: frame, viewId: viewId, args: args)
  }
}

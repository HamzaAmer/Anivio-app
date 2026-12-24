import Flutter
import SwiftUI
import UIKit

/// Native Apple Liquid Glass bottom capsule (iOS 26+), embedded in Flutter
/// as a platform view. This is Apple's own material — refraction, specular
/// highlight and morphing come from the system, not from a drawn imitation.
/// Dart only uses it when the Liquid Glass setting is on and the OS reports
/// support; everywhere else the drawn capsule remains the fallback.
final class NativeGlassTabBarModel: ObservableObject {
  @Published var index: Int
  @Published var rtl: Bool
  @Published var dark: Bool
  var onSelect: ((Int) -> Void)?

  init(index: Int, rtl: Bool, dark: Bool) {
    self.index = index
    self.rtl = rtl
    self.dark = dark
  }
}

private struct NativeTab {
  let symbol: String
  let label: String
}

// Apple SF Symbols only — no drawn glass icons. Order matches the app's
// five tabs: home, season, community, library, more.
private let nativeTabs = [
  NativeTab(symbol: "house.fill", label: "الرئيسية"),
  NativeTab(symbol: "calendar", label: "الموسم"),
  NativeTab(symbol: "message.fill", label: "المجتمع"),
  NativeTab(symbol: "books.vertical.fill", label: "مكتبتي"),
  NativeTab(symbol: "ellipsis", label: "المزيد"),
]

private let anivioCrimson = Color(red: 0.882, green: 0.114, blue: 0.282) // #E11D48

@available(iOS 26.0, *)
struct NativeGlassTabBarView: View {
  @ObservedObject var model: NativeGlassTabBarModel
  @Namespace private var lensSpace

  var body: some View {
    GlassEffectContainer(spacing: 6) {
      HStack(spacing: 0) {
        ForEach(Array(nativeTabs.enumerated()), id: \.offset) { i, tab in
          Button {
            withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
              model.index = i
            }
            model.onSelect?(i)
          } label: {
            VStack(spacing: 2) {
              Image(systemName: tab.symbol)
                .font(.system(size: 20, weight: .semibold))
              Text(tab.label)
                .font(.system(size: 10.5, weight: .bold))
                .lineLimit(1)
            }
            .foregroundStyle(
              model.index == i
                ? Color.white
                : (model.dark ? Color.white.opacity(0.62) : Color.black.opacity(0.62))
            )
            .frame(maxWidth: .infinity)
            .frame(height: 58)
            .background {
              if model.index == i {
                Capsule()
                  .fill(anivioCrimson)
                  .matchedGeometryEffect(id: "lens", in: lensSpace)
              }
            }
            .contentShape(Capsule())
          }
          .buttonStyle(.plain)
          .accessibilityLabel(tab.label)
          .accessibilityAddTraits(model.index == i ? [.isButton, .isSelected] : [.isButton])
        }
      }
      .padding(5)
      .glassEffect(.regular.interactive(), in: .capsule)
    }
    .environment(\.layoutDirection, model.rtl ? .rightToLeft : .leftToRight)
    .preferredColorScheme(model.dark ? .dark : .light)
  }
}

final class NativeGlassTabBarPlatformView: NSObject, FlutterPlatformView {
  private let container: UIView
  private let model: NativeGlassTabBarModel
  private let channel: FlutterMethodChannel
  private var hosting: UIViewController?

  init(
    frame: CGRect,
    viewId: Int64,
    args: Any?,
    messenger: FlutterBinaryMessenger
  ) {
    let params = args as? [String: Any] ?? [:]
    model = NativeGlassTabBarModel(
      index: params["index"] as? Int ?? 0,
      rtl: params["rtl"] as? Bool ?? true,
      dark: params["dark"] as? Bool ?? true
    )
    channel = FlutterMethodChannel(
      name: "anivio/native-glass-tab-bar/\(viewId)",
      binaryMessenger: messenger
    )
    container = UIView(frame: frame)
    container.backgroundColor = .clear
    super.init()

    model.onSelect = { [weak self] i in
      self?.channel.invokeMethod("onSelect", arguments: i)
    }
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(nil); return }
      switch call.method {
      case "setIndex":
        if let i = call.arguments as? Int {
          DispatchQueue.main.async {
            withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
              self.model.index = i
            }
          }
        }
        result(nil)
      case "setAppearance":
        let p = call.arguments as? [String: Any] ?? [:]
        DispatchQueue.main.async {
          if let rtl = p["rtl"] as? Bool { self.model.rtl = rtl }
          if let dark = p["dark"] as? Bool { self.model.dark = dark }
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    if #available(iOS 26.0, *) {
      let host = UIHostingController(rootView: NativeGlassTabBarView(model: model))
      host.view.backgroundColor = .clear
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

final class NativeGlassTabBarFactory: NSObject, FlutterPlatformViewFactory {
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
    NativeGlassTabBarPlatformView(
      frame: frame, viewId: viewId, args: args, messenger: messenger
    )
  }
}

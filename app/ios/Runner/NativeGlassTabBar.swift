import Flutter
import SwiftUI
import UIKit

/// Native Apple Liquid Glass bottom capsule (iOS 26+), embedded in Flutter
/// as a platform view.
///
/// NOT a SwiftUI TabView: embedding TabView in a 70pt platform view made
/// the system paint its own opaque (white) content background behind the
/// bar and swallow plain taps — navigation only happened on hold/drag.
/// This is a plain glass capsule with our own touch handling instead:
/// touch-down on a tab selects it immediately, dragging slides the lens
/// with the finger and selects as it crosses tabs. The material, lens
/// refraction and magnification are Apple's glassEffect; the background
/// stays fully transparent so the app shows through.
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

// Apple SF Symbols only — no drawn glass icons. Reading order matches the
// app's five tabs: home, season, community, library, more. In RTL home
// sits at the right edge.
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
  /// Lens position in reading-order fractions (0...4) while touching;
  /// nil when idle, so the lens rests exactly on the selected tab.
  @State private var dragFraction: CGFloat? = nil
  @State private var pressed = false

  private var fraction: CGFloat {
    dragFraction ?? CGFloat(model.index)
  }

  var body: some View {
    GeometryReader { geo in
      let w = geo.size.width
      let h = geo.size.height
      let slot = w / CGFloat(nativeTabs.count)
      // Center x of reading-order fraction f.
      let centerX: (CGFloat) -> CGFloat = { f in
        model.rtl ? w - slot * (f + 0.5) : slot * (f + 0.5)
      }
      // Reading-order fraction for a touch x.
      let fractionAt: (CGFloat) -> CGFloat = { x in
        let raw = model.rtl ? (w - x) / slot - 0.5 : x / slot - 0.5
        return min(max(raw, 0), CGFloat(nativeTabs.count - 1))
      }

      // NO GlassEffectContainer and content is NOT inside any glass:
      // Hamza screenshot showed icons/labels magnified, blurred and
      // unreadable because the container refracts sibling content and
      // merges capsule+lens into edge blobs. Glass layers sit below;
      // icons/labels render crisp above, never scaled.
      ZStack {
        // The capsule: Apple's glass, dark-tinted, fully transparent
        // outside its rounded shape — no white box behind the bar.
        Color.clear
          .glassEffect(
            .regular.tint(Color.black.opacity(model.dark ? 0.22 : 0.04)),
            in: .capsule
          )
          .frame(width: w, height: h)

        Capsule()
          .stroke(Color.white.opacity(model.dark ? 0.18 : 0.35), lineWidth: 1)
          .frame(width: w - 1, height: h - 1)

        // The lens: crimson glass pill that magnifies slightly while the
        // finger is down and slides with it.
        Color.clear
          .glassEffect(
            .regular.tint(anivioCrimson.opacity(0.38)),
            in: .capsule
          )
          .frame(width: min(slot - 10, 68), height: h - 14)
          .scaleEffect(pressed ? 1.06 : 1.0)
          .animation(.spring(response: 0.32, dampingFraction: 0.62), value: pressed)
          .position(x: centerX(fraction), y: h / 2)
          .animation(
            dragFraction == nil
              ? .spring(response: 0.38, dampingFraction: 0.74)
              : .interactiveSpring(response: 0.18, dampingFraction: 0.86),
            value: fraction
          )

        // Icons + labels.
        ForEach(Array(nativeTabs.enumerated()), id: \.offset) { i, tab in
          let on = abs(fraction - CGFloat(i)) < 0.5
          VStack(spacing: 2) {
            Image(systemName: tab.symbol)
              .font(.system(size: 23, weight: .semibold))
            Text(tab.label)
              .font(.system(size: 10.5, weight: .bold))
              .lineLimit(1)
          }
          .foregroundStyle(
            on ? Color.white : (model.dark ? Color.white.opacity(0.78) : Color.black.opacity(0.55))
          )
          .frame(width: slot, height: h)
          .position(x: centerX(CGFloat(i)), y: h / 2)
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(tab.label)
          .accessibilityAddTraits(on ? [.isButton, .isSelected] : [.isButton])
        }
      }
      .frame(width: w, height: h)
      .clipShape(Capsule())
      .contentShape(Capsule())
      // One gesture for tap and drag: minimumDistance 0 means touch-down
      // itself selects — a plain tap navigates immediately, no hold.
      .gesture(
        DragGesture(minimumDistance: 0)
          .onChanged { value in
            if !pressed {
              withAnimation(.spring(response: 0.32, dampingFraction: 0.62)) { pressed = true }
            }
            let f = fractionAt(value.location.x)
            dragFraction = f
            let i = Int(f.rounded())
            if i != model.index {
              model.index = i
              model.onSelect?(i)
            }
          }
          .onEnded { value in
            let i = Int(fractionAt(value.location.x).rounded())
            if i != model.index {
              model.index = i
              model.onSelect?(i)
            }
            withAnimation(.spring(response: 0.38, dampingFraction: 0.68)) {
              dragFraction = nil
              pressed = false
            }
          }
      )
    }
    .background(Color.clear)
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
    container.isOpaque = false
    super.init()

    model.onSelect = { [weak self] i in
      self?.channel.invokeMethod("onSelect", arguments: i)
    }
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(nil); return }
      switch call.method {
      case "setIndex":
        if let i = call.arguments as? Int, i != self.model.index {
          DispatchQueue.main.async {
            withAnimation(.spring(response: 0.38, dampingFraction: 0.74)) {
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
      host.view.isOpaque = false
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

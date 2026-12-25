import Flutter
import SwiftUI
import UIKit

/// Genuine native Apple tab shell (iOS 26+), experimental branch only.
///
/// Architecture chosen after evaluating the alternatives:
/// - FlutterEngineGroup with one engine per tab was rejected: five Dart
///   isolates would each own a copy of session, library, progress and
///   plugin state, and cross-tab routes (details -> player, community
///   focus, Mia) would need a sync protocol between isolates.
/// - This shell keeps ONE Flutter engine and ONE FlutterViewController.
///   SwiftUI's TabView owns the five tabs, so the Liquid Glass bar, lens,
///   magnification, refraction and minimize behaviour are drawn by the
///   system itself — no drawn lens, no glassEffect imitation.
/// - The single Flutter view is adopted by the selected tab's container
///   and moved on selection. All tab state lives in Dart's IndexedStack,
///   exactly as before, so switching tabs preserves scroll and state.
/// - Dart remains the source of truth for navigation: a native tap is
///   reported over `anivio/native-tab-shell` and Dart's shell pops to
///   the tab / gates to login exactly as the capsule bar did. Dart
///   pushes back {visible, index, dark} for pushed routes (lens),
///   chrome-hidden routes (player/reader/AI/login), scroll-hide,
///   sheets and the Liquid Glass setting. The bar starts hidden until
///   Dart's first state arrives, so sign-in and glass-off never flash it.
///
/// Known gaps to judge on device: re-tapping the current tab has no
/// SwiftUI callback (scroll-to-top retap is lost in native mode),
/// scroll-hide toggles the system toolbar (content safe area changes),
/// and keyboard/orientation behaviour now passes through the hosting
/// controller.
final class NativeTabShellModel: ObservableObject {
  @Published var selected: Int = 0
  @Published var visible: Bool = false
  @Published var dark: Bool = true

  /// The one Flutter view controller, retained for the app's life.
  weak var flutterViewController: FlutterViewController?
  /// Fired only for genuine user taps, never for Dart-driven selection.
  var onSelect: ((Int) -> Void)?
  /// Selection value Dart just drove; its onChange echo is swallowed.
  private var dartDrivenSelection: Int?

  func setState(visible: Bool, index: Int, dark: Bool) {
    DispatchQueue.main.async {
      if index != self.selected {
        self.dartDrivenSelection = index
        withAnimation(.spring(response: 0.38, dampingFraction: 0.8)) {
          self.selected = index
        }
      }
      if dark != self.dark { self.dark = dark }
      if visible != self.visible {
        withAnimation(.easeOut(duration: 0.3)) {
          self.visible = visible
        }
      }
    }
  }

  func userSelected(_ index: Int) {
    if dartDrivenSelection == index {
      dartDrivenSelection = nil
      return
    }
    onSelect?(index)
  }

  /// Moves the single Flutter view into the selected tab's container.
  func adoptFlutterView(into container: UIView) {
    guard let flutterView = flutterViewController?.view else { return }
    if flutterView.superview === container { return }
    flutterView.removeFromSuperview()
    flutterView.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(flutterView)
    NSLayoutConstraint.activate([
      flutterView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
      flutterView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
      flutterView.topAnchor.constraint(equalTo: container.topAnchor),
      flutterView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
    ])
  }
}

private struct ShellTab {
  let symbol: String
  let label: String
}

// Apple SF Symbols only, untouched. Reading order matches the app's
// five tabs; the shell forces RTL so home sits at the right edge,
// exactly as the approved capsule.
private let shellTabs = [
  ShellTab(symbol: "house.fill", label: "الرئيسية"),
  ShellTab(symbol: "calendar", label: "الموسم"),
  ShellTab(symbol: "message.fill", label: "المجتمع"),
  ShellTab(symbol: "books.vertical.fill", label: "مكتبتي"),
  ShellTab(symbol: "ellipsis", label: "المزيد"),
]

private let shellCrimson = Color(red: 0.882, green: 0.114, blue: 0.282) // #E11D48

/// One tab's content: a plain container that adopts the single
/// Flutter view while its tab is selected. Unselected tabs show the
/// app background only; their Dart state stays alive in IndexedStack.
@available(iOS 26.0, *)
private struct FlutterTabContainer: UIViewRepresentable {
  let tab: Int
  @ObservedObject var model: NativeTabShellModel

  func makeUIView(context: Context) -> UIView {
    let view = UIView()
    view.backgroundColor = model.dark
      ? UIColor(red: 0.02, green: 0.02, blue: 0.02, alpha: 1)
      : UIColor(red: 0.965, green: 0.953, blue: 0.933, alpha: 1)
    return view
  }

  func updateUIView(_ uiView: UIView, context: Context) {
    uiView.backgroundColor = model.dark
      ? UIColor(red: 0.02, green: 0.02, blue: 0.02, alpha: 1)
      : UIColor(red: 0.965, green: 0.953, blue: 0.933, alpha: 1)
    if model.selected == tab {
      model.adoptFlutterView(into: uiView)
    }
  }
}

@available(iOS 26.0, *)
struct NativeTabShellView: View {
  @ObservedObject var model: NativeTabShellModel

  var body: some View {
    TabView(selection: $model.selected) {
      ForEach(Array(shellTabs.enumerated()), id: \.offset) { i, tab in
        FlutterTabContainer(tab: i, model: model)
          .ignoresSafeArea()
          .toolbar(model.visible ? .visible : .hidden, for: .tabBar)
          .tabItem {
            Label(tab.label, systemImage: tab.symbol)
          }
          .tag(i)
      }
    }
    // The system minimize behaviour; Flutter scroll views are not
    // native, so Dart's scroll-hide still drives toolbar visibility.
    .tabBarMinimizeBehavior(.onScrollDown)
    .tint(shellCrimson)
    .environment(\.layoutDirection, .rightToLeft)
    .preferredColorScheme(model.dark ? .dark : .light)
    .onChange(of: model.selected) { _, newValue in
      model.userSelected(newValue)
    }
  }
}

/// Hosting controller that forwards orientation and status-bar
/// decisions to the Flutter view controller, so the player's
/// landscape lock and the app's status-bar style keep working
/// through the native shell.
@available(iOS 26.0, *)
final class NativeTabShellHostingController:
  UIHostingController<NativeTabShellView>
{
  private let model: NativeTabShellModel

  init(model: NativeTabShellModel) {
    self.model = model
    super.init(rootView: NativeTabShellView(model: model))
    view.backgroundColor = UIColor(red: 0.02, green: 0.02, blue: 0.02, alpha: 1)
  }

  @MainActor required dynamic init?(coder aDecoder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
    model.flutterViewController?.supportedInterfaceOrientations ?? .all
  }

  override var preferredInterfaceOrientationForPresentation:
    UIInterfaceOrientation
  {
    model.flutterViewController?
      .preferredInterfaceOrientationForPresentation ?? .portrait
  }

  override var childForStatusBarStyle: UIViewController? {
    model.flutterViewController
  }

  override var childForStatusBarHidden: UIViewController? {
    model.flutterViewController
  }
}

import Flutter
import UIKit

/// Genuine native Apple tab shell (iOS 26+), experimental branch only.
///
/// Why UIKit, not SwiftUI: the first attempt hosted the single
/// FlutterViewController inside a SwiftUI TabView and moved its view
/// between UIViewRepresentable containers from inside `updateUIView`.
/// That crashed on Hamza's iPhone at launch (black screen, back to
/// home). Mutating the view hierarchy during SwiftUI's update pass,
/// with the Flutter controller parented to the outer hosting
/// controller while its view lived inside TabView's internal
/// containers, breaks UIKit containment and Flutter's surface
/// attach/detach lifecycle.
///
/// This shell is a plain UITabBarController — still Apple's own bar:
/// on iOS 26 the system draws the Liquid Glass capsule, lens,
/// magnification and refraction itself, with no drawn imitation and
/// no tab-bar appearance customisation (custom appearances are what
/// switch the glass off). One Flutter engine and one
/// FlutterViewController are kept; the controller is re-parented
/// into the selected tab's container with the full containment
/// dance (willMove/removeFromParent/addChild/didMove), and only
/// after the shell is in the window, never during scene setup.
/// All tab state lives in Dart's IndexedStack exactly as before.
///
/// Dart remains the source of truth for navigation: a native tap is
/// reported over `anivio/native-tab-shell`; Dart pushes back
/// {visible, index, dark} for pushed routes, chrome-hidden routes
/// (player/reader/AI/login), scroll-hide, sheets and the Liquid
/// Glass setting. The bar starts hidden until Dart's first state
/// arrives, so sign-in and glass-off never flash it. Programmatic
/// `selectedIndex` changes do not fire the delegate, so Dart-driven
/// selection never echoes back as a fake tap; a genuine re-tap of
/// the current tab does fire it, preserving scroll-to-top.
@available(iOS 26.0, *)
final class NativeTabShellController: UITabBarController,
  UITabBarControllerDelegate
{
  /// Fired only for genuine user taps, never for Dart-driven selection.
  var onSelect: ((Int) -> Void)?

  private let flutterViewController: FlutterViewController
  private var containers: [NativeTabContainerController] = []
  private var barVisible = false
  private var dark = true

  private static let tabs: [(symbol: String, label: String)] = [
    ("house.fill", "الرئيسية"),
    ("calendar", "الموسم"),
    ("message.fill", "المجتمع"),
    ("books.vertical.fill", "مكتبتي"),
    ("ellipsis", "المزيد"),
  ]

  init(flutterViewController: FlutterViewController) {
    self.flutterViewController = flutterViewController
    super.init(nibName: nil, bundle: nil)

    containers = Self.tabs.enumerated().map { index, tab in
      let container = NativeTabContainerController()
      container.tabBarItem = UITabBarItem(
        title: tab.label,
        image: UIImage(systemName: tab.symbol),
        tag: index
      )
      return container
    }
    viewControllers = containers
    delegate = self

    // Apple SF Symbols untouched; crimson tint only. No appearance
    // objects: on iOS 26 any custom tab-bar appearance replaces the
    // system Liquid Glass with the old flat bar.
    tabBar.tintColor = UIColor(
      red: 0.882, green: 0.114, blue: 0.282, alpha: 1) // #E11D48
    // Home at the right edge, exactly as the approved capsule.
    tabBar.semanticContentAttribute = .forceRightToLeft
    // Dart drives scroll-hide (Flutter scroll views are invisible to
    // the system), so the system's own minimize stays out of the way.
    tabBarMinimizeBehavior = .never

    overrideUserInterfaceStyle = .dark
    view.backgroundColor = Self.background(dark: true)
    // Hidden until Dart's first state: no flash over sign-in, and
    // glass-off keeps the drawn capsule with this bar invisible.
    tabBar.alpha = 0
    tabBar.isUserInteractionEnabled = false
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  private static func background(dark: Bool) -> UIColor {
    dark
      ? UIColor(red: 0.02, green: 0.02, blue: 0.02, alpha: 1)
      : UIColor(red: 0.965, green: 0.953, blue: 0.933, alpha: 1)
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    // First adoption happens here, with the shell already in the
    // window and real bounds — not during scene connection, which
    // is where the SwiftUI attempt tore the Flutter view out of the
    // window before first frame.
    adoptFlutterViewController()
  }

  /// Re-parents the single Flutter controller into the selected
  /// tab's container with proper UIKit containment.
  private func adoptFlutterViewController() {
    let container = containers[selectedIndex]
    if flutterViewController.parent === container { return }
    if flutterViewController.parent != nil {
      flutterViewController.willMove(toParent: nil)
      flutterViewController.view.removeFromSuperview()
      flutterViewController.removeFromParent()
    }
    container.addChild(flutterViewController)
    let flutterView = flutterViewController.view!
    flutterView.translatesAutoresizingMaskIntoConstraints = false
    container.view.addSubview(flutterView)
    NSLayoutConstraint.activate([
      flutterView.leadingAnchor.constraint(
        equalTo: container.view.leadingAnchor),
      flutterView.trailingAnchor.constraint(
        equalTo: container.view.trailingAnchor),
      flutterView.topAnchor.constraint(equalTo: container.view.topAnchor),
      flutterView.bottomAnchor.constraint(
        equalTo: container.view.bottomAnchor),
    ])
    flutterViewController.didMove(toParent: container)
  }

  func setState(visible: Bool, index: Int, dark: Bool) {
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      if dark != self.dark {
        self.dark = dark
        self.overrideUserInterfaceStyle = dark ? .dark : .light
        self.view.backgroundColor = Self.background(dark: dark)
        for container in self.containers {
          container.view.backgroundColor = Self.background(dark: dark)
        }
      }
      if index != self.selectedIndex,
        self.containers.indices.contains(index)
      {
        self.selectedIndex = index
        self.adoptFlutterViewController()
      }
      if visible != self.barVisible {
        self.barVisible = visible
        self.tabBar.isUserInteractionEnabled = visible
        UIView.animate(withDuration: 0.25) {
          self.tabBar.alpha = visible ? 1 : 0
        }
      }
    }
  }

  // MARK: - UITabBarControllerDelegate

  func tabBarController(
    _ tabBarController: UITabBarController,
    didSelect viewController: UIViewController
  ) {
    adoptFlutterViewController()
    onSelect?(selectedIndex)
  }

  // MARK: - Orientation and status bar forward to Flutter

  override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
    flutterViewController.supportedInterfaceOrientations
  }

  override var shouldAutorotate: Bool {
    flutterViewController.shouldAutorotate
  }

  override var childForStatusBarStyle: UIViewController? {
    selectedViewController
  }

  override var childForStatusBarHidden: UIViewController? {
    selectedViewController
  }
}

/// One tab's content: a plain container that hosts the single
/// Flutter controller while its tab is selected. Unselected tabs
/// show the app background only; their Dart state stays alive in
/// IndexedStack.
@available(iOS 26.0, *)
final class NativeTabContainerController: UIViewController {
  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = UIColor(
      red: 0.02, green: 0.02, blue: 0.02, alpha: 1)
  }

  override var childForStatusBarStyle: UIViewController? {
    children.first
  }

  override var childForStatusBarHidden: UIViewController? {
    children.first
  }
}

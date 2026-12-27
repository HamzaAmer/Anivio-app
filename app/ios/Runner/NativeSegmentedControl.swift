import Flutter
import UIKit

/// Apple's own UISegmentedControl as a platform view. On iOS 26 the
/// system draws the Liquid Glass capsule and the sliding, magnifying
/// lens itself — Dart only mounts this when Liquid Glass is on and
/// `anivio/native-glass` reported support, so older iOS, Android and
/// glass-off keep the drawn capsule exactly as approved.
///
/// No background/divider images and no appearance objects: those are
/// what switch the system glass off. Only the crimson tint, the title
/// colours/font and the segment widths are set. Reading order comes
/// from Dart (`rtl`): the first label sits at the right edge in RTL,
/// exactly as in the approved preview.
final class NativeSegmentedContainerView: UIView {
  var onLayout: (() -> Void)?
  override func layoutSubviews() {
    super.layoutSubviews()
    onLayout?()
  }
}

final class NativeSegmentedControlPlatformView: NSObject, FlutterPlatformView {
  private let container: NativeSegmentedContainerView
  private let control: UISegmentedControl
  private let channel: FlutterMethodChannel

  private var titles: [String] = []
  private var weights: [Double]?
  private var fontSize: CGFloat = 13.5
  private var dark = true
  private var tintAlpha: CGFloat = 0.45
  private var lastWidth: CGFloat = 0
  private var applyingWidths = false
  private var lastStyleKey: String?
  private var lastEnabledKey: String?

  init(frame: CGRect, viewId: Int64, args: Any?, messenger: FlutterBinaryMessenger) {
    let params = args as? [String: Any] ?? [:]
    container = NativeSegmentedContainerView(frame: frame)
    container.backgroundColor = .clear
    container.isOpaque = false
    control = UISegmentedControl(items: [])
    channel = FlutterMethodChannel(
      name: "anivio/native-segmented-control/\(viewId)",
      binaryMessenger: messenger)
    super.init()

    control.translatesAutoresizingMaskIntoConstraints = false
    control.backgroundColor = .clear
    control.isOpaque = false
    // Equal segments unless Dart sends flex-grow weights (the details
    // tabs widen «الشخصيات والطاقم» by 1.55, as in the preview).
    control.apportionsSegmentWidthsByContent = false
    container.addSubview(control)
    NSLayoutConstraint.activate([
      control.leadingAnchor.constraint(equalTo: container.leadingAnchor),
      control.trailingAnchor.constraint(equalTo: container.trailingAnchor),
      control.topAnchor.constraint(equalTo: container.topAnchor),
      control.bottomAnchor.constraint(equalTo: container.bottomAnchor),
    ])
    control.addTarget(self, action: #selector(changed), for: .valueChanged)
    container.onLayout = { [weak self] in self?.applyWidths() }

    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(nil); return }
      if call.method == "setHidden" {
        self.container.isHidden = call.arguments as? Bool ?? false
      } else if call.method == "setState", let p = call.arguments as? [String: Any] {
        self.apply(p)
      }
      result(nil)
    }
    apply(params)
  }

  deinit {
    channel.setMethodCallHandler(nil)
    control.removeTarget(self, action: #selector(changed), for: .valueChanged)
    container.onLayout = nil
  }

  func view() -> UIView { container }

  @objc private func changed() {
    let index = control.selectedSegmentIndex
    guard index != UISegmentedControl.noSegment else { return }
    channel.invokeMethod("onSelect", arguments: index)
  }

  /// Dart is the source of truth: titles, selection, direction and
  /// brightness all arrive here, at creation and on every change.
  /// Programmatic `selectedSegmentIndex` never fires `.valueChanged`,
  /// so a Dart-driven change cannot echo back as a fake tap.
  private func apply(_ params: [String: Any]) {
    if let size = params["fontSize"] as? Double { fontSize = CGFloat(size) }
    if let value = params["dark"] as? Bool { dark = value }
    if let alpha = params["tintAlpha"] as? Double { tintAlpha = CGFloat(alpha) }
    let newWeights = (params["weights"] as? [Double])?.map { max($0, 0.01) }
    if newWeights != weights {
      weights = newWeights
      lastWidth = 0
    }

    // Style only when it actually changed: Dart pushes the full state
    // on every selection (including the echo of a native tap), and
    // re-applying attributes/tints mid-lens-animation made the pill
    // jump and briefly duplicate.
    let rtl = params["rtl"] as? Bool ?? true
    let styleKey = "\(rtl)|\(dark)|\(fontSize)|\(tintAlpha)"
    let styleChanged = styleKey != lastStyleKey
    if styleChanged {
      lastStyleKey = styleKey
      let semantic: UISemanticContentAttribute =
        rtl ? .forceRightToLeft : .forceLeftToRight
      container.semanticContentAttribute = semantic
      control.semanticContentAttribute = semantic
      let style: UIUserInterfaceStyle = dark ? .dark : .light
      container.overrideUserInterfaceStyle = style
      control.overrideUserInterfaceStyle = style

      // Crimson lens, matching the preview's rgba(225,29,72,.38) top
      // stop for the details tabs; the glass itself is Apple's.
      let crimson = UIColor(red: 0.882, green: 0.114, blue: 0.282, alpha: 1)
      control.tintColor = crimson
      // No selectedSegmentTintColor: it paints a flat fill over
      // Apple's glass lens (details tabs flat dark, Hamza video).
      control.selectedSegmentTintColor = nil
    }

    let newTitles = params["titles"] as? [String] ?? []
    if newTitles != titles {
      // Update titles in place when the count is unchanged (counts
      // ticking 2->3): removeAllSegments rebuilt the control and the
      // lens jumped/duplicated mid-animation.
      if newTitles.count == titles.count, control.numberOfSegments == newTitles.count {
        for (index, title) in newTitles.enumerated() where title != titles[index] {
          control.setTitle(title, forSegmentAt: index)
        }
      } else {
        control.removeAllSegments()
        for (index, title) in newTitles.enumerated() {
          control.insertSegment(withTitle: title, at: index, animated: false)
        }
        lastWidth = 0
      }
      titles = newTitles
    }

    if styleChanged {
      let font = UIFont.systemFont(ofSize: fontSize, weight: .bold)
      let resting = dark
        ? UIColor(red: 0.788, green: 0.773, blue: 0.800, alpha: 1) // #c9c5cc
        : UIColor(white: 0, alpha: 0.78)
      control.setTitleTextAttributes(
        [.font: font, .foregroundColor: resting], for: .normal)
      // Selected label: white on the dark lens, ink in light
      // mode, where Apple's lens is pale and white washes out.
      let selected = dark
        ? UIColor.white
        : UIColor(red: 0.082, green: 0.082, blue: 0.106, alpha: 1) // #15151B
      control.setTitleTextAttributes(
        [.font: font, .foregroundColor: selected], for: .selected)
    }

    let enabled = params["enabled"] as? Bool ?? true
    let disabled = Set(params["disabled"] as? [Int] ?? [])
    let enabledKey = "\(enabled)|\(disabled.sorted())|\(titles.count)"
    if enabledKey != lastEnabledKey {
      lastEnabledKey = enabledKey
      control.isEnabled = enabled
      for index in titles.indices {
        control.setEnabled(enabled && !disabled.contains(index), forSegmentAt: index)
      }
    }

    if let selected = params["selected"] as? Int,
      titles.indices.contains(selected),
      control.selectedSegmentIndex != selected
    {
      control.selectedSegmentIndex = selected
    }
    applyWidths()
  }

  /// Segment widths follow the preview's flex row: each tab's base is
  /// its title plus 8pt of padding, and the free space is shared by
  /// flex-grow weight — so «الشخصيات والطاقم» (grow 1.55) is the wide
  /// segment and no label is clipped. Without weights the system
  /// keeps its equal segments.
  private func applyWidths(force: Bool = false) {
    guard !applyingWidths, let weights, weights.count == titles.count,
      !titles.isEmpty
    else { return }
    let width = container.bounds.width
    guard width > 0, force || abs(width - lastWidth) > 0.5 else { return }
    lastWidth = width
    applyingWidths = true
    defer { applyingWidths = false }

    let font = UIFont.systemFont(ofSize: fontSize, weight: .bold)
    let bases = titles.map {
      ceil(($0 as NSString).size(withAttributes: [.font: font]).width) + 8
    }
    let baseTotal = bases.reduce(0, +)
    let growTotal = weights.reduce(0, +)
    let free = width - baseTotal
    for index in titles.indices {
      let segmentWidth: CGFloat
      if free >= 0 {
        segmentWidth = bases[index] + free * CGFloat(weights[index] / growTotal)
      } else {
        // Narrower than the titles: shrink proportionally (flex-shrink)
        // rather than letting the last segment fall off the capsule.
        segmentWidth = width * bases[index] / baseTotal
      }
      control.setWidth(segmentWidth, forSegmentAt: index)
    }
  }
}

final class NativeSegmentedControlFactory: NSObject, FlutterPlatformViewFactory {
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
    NativeSegmentedControlPlatformView(
      frame: frame, viewId: viewId, args: args, messenger: messenger)
  }
}

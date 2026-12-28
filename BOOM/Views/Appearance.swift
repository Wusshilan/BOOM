import SwiftUI

enum LiquidGlassMode: String, CaseIterable {
    case system = "跟随系统", custom = "自定义"

    static let storageKey = "liquidGlassMode"
    static let strengthKey = "liquidGlassStrength"
    static let defaultStrength = 0.75
}

private struct BoomGlassEffect<S: Shape>: ViewModifier {
    @AppStorage(LiquidGlassMode.storageKey) private var mode = LiquidGlassMode.system
    @AppStorage(LiquidGlassMode.strengthKey) private var strength = LiquidGlassMode.defaultStrength
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let glass: Glass
    let shape: S

    func body(content: Content) -> some View {
        let canAdjust = mode == .custom && !reduceTransparency
        let opacity = canAdjust ? (1 - min(1, max(0, strength))) * 0.78 : 0
        content
            .background {
                if opacity > 0 {
                    shape.fill(Color(nsColor: .windowBackgroundColor).opacity(opacity))
                }
            }
            .glassEffect(glass, in: shape)
    }
}

extension View {
    func boomGlassEffect<S: Shape>(_ glass: Glass = .regular, in shape: S) -> some View {
        modifier(BoomGlassEffect(glass: glass, shape: shape))
    }

    func preferenceReveal() -> some View {
        transition(.opacity.combined(with: .offset(y: -5)))
    }

    func animatePreferenceReveal<Value: Equatable>(_ value: Value) -> some View {
        modifier(PreferenceRevealAnimation(value: value))
    }
}

private struct PreferenceRevealAnimation<Value: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let value: Value

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: value)
    }
}

enum GlassPresentation {
    static func motion(opening: Bool, reduceMotion: Bool) -> Animation? {
        guard !reduceMotion else { return nil }
        return opening ? .easeOut(duration: 0.20) : .easeIn(duration: 0.14)
    }

    static func transition(anchor: UnitPoint = .center, offset: CGFloat = 8, reduceMotion: Bool) -> AnyTransition {
        guard !reduceMotion else { return .identity }
        return .asymmetric(
            insertion: .scale(scale: 0.96, anchor: anchor)
                .combined(with: .offset(y: offset))
                .combined(with: .opacity),
            removal: .scale(scale: 0.98, anchor: anchor)
                .combined(with: .offset(y: offset / 2))
                .combined(with: .opacity)
        )
    }
}

struct GlassPresentationLayer<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let isPresented: Bool
    var anchor: UnitPoint = .center
    var offset: CGFloat = 8
    @ViewBuilder var content: () -> Content

    var body: some View {
        ZStack {
            if isPresented {
                content()
                    .transition(GlassPresentation.transition(anchor: anchor, offset: offset, reduceMotion: reduceMotion))
                    .zIndex(1)
            }
        }
        .allowsHitTesting(isPresented)
        .accessibilityHidden(!isPresented)
        .animation(GlassPresentation.motion(opening: isPresented, reduceMotion: reduceMotion), value: isPresented)
    }
}

enum PageAnimation: String, CaseIterable {
    case slide = "平移", curl = "仿真", cover = "覆盖", fade = "渐变", none = "无动画"

    static func migrate(_ defaults: UserDefaults) {
        if defaults.bool(forKey: "disablePageAnimation") {
            defaults.set(Self.none.rawValue, forKey: "pageAnimation")
        } else if defaults.string(forKey: "pageAnimation") == nil,
                  let old = defaults.object(forKey: "curl") as? Bool {
            defaults.set((old ? Self.curl : Self.slide).rawValue, forKey: "pageAnimation")
        }
        defaults.removeObject(forKey: "disablePageAnimation")
    }
}

struct AnimationPicker: View {
    @AppStorage("pageAnimation") private var animation = PageAnimation.curl

    var body: some View {
        ReaderSegments(label: "翻页动画", selection: $animation,
                       options: PageAnimation.allCases.map { ($0, $0.rawValue) })
            .fixedSize(horizontal: false, vertical: true)
    }
}

enum PaperFit: String, CaseIterable {
    case fill = "铺满窗口", width = "适应宽度", fit = "完整显示"
}

enum PaperColor: String, CaseIterable {
    case ink = "纯黑", graphite = "深灰", ash = "浅灰", cream = "米白", white = "纯白"

    var color: Color {
        switch self {
        case .ink: .black
        case .graphite: Color(white: 0.15)
        case .ash: Color(white: 0.78)
        case .cream: Color(red: 0.96, green: 0.93, blue: 0.85)
        case .white: .white
        }
    }
    var scheme: ColorScheme { self == .ink || self == .graphite ? .dark : .light }
}

enum ReaderScale {
    static let standard = 1.25
    static let interface = 1.0...1.5
    static let text = 0.9...1.5
}

extension EnvironmentValues {
    @Entry var typeScale: CGFloat = 1
}

private struct ReaderTypography: ViewModifier {
    @AppStorage("fontScale") private var fontScale = ReaderScale.standard
    let layoutScale: CGFloat

    func body(content: Content) -> some View {
        // Compensate for the actual transform, including small-window constraints.
        let factor = fontScale / layoutScale
        content
            .environment(\.typeScale, factor)
            .font(.system(size: NSFont.systemFontSize * factor))
    }
}

private struct MiFont: ViewModifier {
    @Environment(\.typeScale) private var factor
    let size: CGFloat
    let weight: Font.Weight

    func body(content: Content) -> some View {
        content.font(.mi(size * factor, weight))
    }
}

extension View {
    func readerTypography(layoutScale: CGFloat = 1) -> some View {
        modifier(ReaderTypography(layoutScale: layoutScale))
    }

    func miFont(_ size: CGFloat, _ weight: Font.Weight = .regular) -> some View {
        modifier(MiFont(size: size, weight: weight))
    }
}

// Native button styles supply their own font. Set ours inside the label so
// text follows the reader's font preference without changing the glass shape.
struct GlassCapsuleStyle: PrimitiveButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        let button = Button(role: configuration.role, action: configuration.trigger) {
            configuration.label.miFont(13, .medium).padding(.horizontal, 3)
        }
        .buttonBorderShape(.capsule)
        if prominent {
            button.buttonStyle(.glassProminent)
        } else {
            button.buttonStyle(.glass)
        }
    }
}

extension PrimitiveButtonStyle where Self == GlassCapsuleStyle {
    static var glassCapsule: Self { Self() }
    static var glassCapsuleProminent: Self { Self(prominent: true) }
}

// SwiftUI's segmented picker ignores the font on its labels on macOS.
// Keep the native keyboard and accessibility behavior, setting the font directly.
struct ReaderSegments<Value: Equatable>: NSViewRepresentable {
    @Environment(\.typeScale) private var typeScale
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.locale) private var locale
    let label: String
    @Binding var selection: Value
    let options: [(Value, String)]
    var compact = false
    var keepsEnabledAppearance = false
    var systemImages: [String] = []
    var showsTitles = true

    final class Coordinator: NSObject {
        var select: (Int) -> Void = { _ in }
        @objc func changed(_ sender: NSSegmentedControl) { select(sender.selectedSegment) }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(labels: options.map { AppText.string($0.1, locale: locale) }, trackingMode: .selectOne,
                                         target: context.coordinator, action: #selector(Coordinator.changed(_:)))
        control.borderShape = .capsule
        control.selectedSegmentBezelColor = NSColor(.boom)
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        let size = (compact ? 11 : 13) * typeScale
        let controlSize: NSControl.ControlSize = size > 15 ? .large : compact && size <= 12 ? .small : .regular
        if control.controlSize != controlSize { control.controlSize = controlSize }
        if control.font?.pointSize != size {
            control.font = .systemFont(ofSize: size)
            control.invalidateIntrinsicContentSize()
        }
        let showsEnabled = isEnabled || keepsEnabledAppearance
        if control.isEnabled != showsEnabled { control.isEnabled = showsEnabled }
        let blocksFocus = keepsEnabledAppearance && !isEnabled
        if control.refusesFirstResponder != blocksFocus {
            control.refusesFirstResponder = blocksFocus
            if blocksFocus, let window = control.window, window.firstResponder === control {
                window.makeFirstResponder(nil)
            }
        }
        control.setAccessibilityLabel(AppText.string(label, locale: locale))
        if control.segmentCount != options.count { control.segmentCount = options.count }
        for (index, option) in options.enumerated() {
            let localized = AppText.string(option.1, locale: locale)
            let title = showsTitles ? localized : ""
            if control.label(forSegment: index) != title {
                control.setLabel(title, forSegment: index)
            }
            if systemImages.indices.contains(index) {
                control.setImage(NSImage(systemSymbolName: systemImages[index], accessibilityDescription: localized),
                                 forSegment: index)
                control.setToolTip(localized, forSegment: index)
            } else if control.image(forSegment: index) != nil {
                control.setImage(nil, forSegment: index)
                control.setToolTip(nil, forSegment: index)
            }
        }
        let selected = options.firstIndex { $0.0 == selection } ?? -1
        if selected != control.selectedSegment { control.selectedSegment = selected }
        context.coordinator.select = { index in
            if isEnabled, options.indices.contains(index) { selection = options[index].0 }
        }
    }
}

struct InterfaceScale<Content: View>: View {
    @AppStorage("interfaceScale") private var scale = ReaderScale.standard
    var minimumSize: CGSize = .zero
    @ViewBuilder var content: () -> Content

    var body: some View {
        GeometryReader { proxy in
            let factor = max(1, min(scale, proxy.size.width / max(1, minimumSize.width),
                                    proxy.size.height / max(1, minimumSize.height)))
            content()
                .readerTypography(layoutScale: factor)
                .frame(width: proxy.size.width / factor, height: proxy.size.height / factor)
                .scaleEffect(factor, anchor: .topLeading)
        }
    }
}

struct TabRail: View {
    @Environment(Library.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var finger: CGFloat?
    @State private var hovered: SectionTab?
    private let tabs = SectionTab.allCases
    private let stride: CGFloat = 55.5

    private func index(at y: CGFloat) -> Int { min(tabs.count - 1, max(0, Int((y - 5) / stride))) }

    private func select(_ tab: SectionTab) {
        store.tab = tab
        if tab == .search { store.focusSearch += 1 }
    }

    var body: some View {
        let selected = tabs.firstIndex(of: store.tab) ?? 0
        let target = finger.map(index) ?? selected
        let offset = finger.map { min(stride, max(-stride, $0 - 88.5)) } ?? CGFloat(selected - 1) * stride
        let lifted = finger != nil && !reduceMotion
        let motion: Animation? = reduceMotion ? nil : .spring(duration: 0.39, bounce: 0.31)

        ZStack {
            Capsule()
                .fill(Color.primary.opacity(lifted ? 0.03 : 0.085))
                .frame(width: lifted ? 52 : 44, height: lifted ? 71 : 64)
                .boomGlassEffect(.regular.interactive(), in: Capsule())
                .scaleEffect(x: lifted ? 1.05 : 1, y: lifted ? 1.03 : 1)
                .offset(y: offset)
                .animation(lifted ? .interactiveSpring(response: 0.16, dampingFraction: 0.86) : motion, value: offset)
                .animation(motion, value: lifted)
                .allowsHitTesting(false)
            VStack(spacing: 0) {
                ForEach(tabs.indices, id: \.self) { index in
                    let tab = tabs[index]
                    let active = target == index
                    let icon = tab == .home ? "Home" : tab == .books ? "Books" : "Search"
                    Button { select(tab) } label: {
                        Glyph(icon + (active ? "Active" : ""))
                            .foregroundStyle(active ? Color.boom : .primary)
                            .scaleEffect(reduceMotion ? 1 : (active && lifted ? 1.22 : hovered == tab ? 1.1 : 1))
                            .animation(motion, value: target)
                            .animation(motion, value: lifted)
                            .animation(motion, value: hovered)
                            .frame(width: 44, height: stride).contentShape(Rectangle())
                    }
                    .accessibilityLabel(tab.rawValue)
                    .accessibilityAddTraits(active ? .isSelected : [])
                    .help(tab.rawValue)
                    .onHover { hovered = $0 ? tab : nil }
                }
            }.buttonStyle(.plain)
        }
        .frame(width: 48, height: 177)
        .boomGlassEffect(in: Capsule())
        .contentShape(Capsule())
        .highPriorityGesture(
            DragGesture(minimumDistance: 0)
                .updating($finger) { value, location, _ in location = value.location.y }
                .onEnded { value in
                    if abs(value.location.x - 24) < 80 { select(tabs[index(at: value.location.y)]) }
                }
        )
    }
}

extension Binding where Value == Bool {
    var inverted: Self { Binding(get: { !wrappedValue }, set: { wrappedValue = !$0 }) }
}

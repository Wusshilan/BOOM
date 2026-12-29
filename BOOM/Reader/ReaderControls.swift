import SwiftUI

enum ReaderPanel: String {
    case volumes = "分卷目录"
    case pages = "缩略图、书签与想法"
    case options = "阅读设置"
    case paper = "纸质书模拟"
    case ai = "AI 增强"

    var isSettings: Bool { self == .options || self == .paper }
    var width: CGFloat {
        switch self {
        case .volumes: 330
        case .pages: 408
        case .options, .paper, .ai: 374
        }
    }
}

struct ReaderButton: View {
    let icon: String
    let title: String
    var selected = false
    var motion: ReaderToolbarMotion? = nil
    var pressOffset: CGFloat = 0
    var action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        ReaderToolbarButton(motion: motion, pressOffset: pressOffset, action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 36, height: 36)
                .foregroundStyle(selected ? Color.white : .primary)
                .background(selected ? Color.boom : Color.clear, in: Circle())
                .contentShape(Circle())
        }
        .opacity(enabled ? 1 : 0.36)
        .accessibilityLabel(LocalizedStringKey(title))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(LocalizedStringKey(title))
    }
}

struct ReaderSettingsButton: View {
    let selected: Bool
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var activation = 0

    var body: some View {
        Button(action: action) {
            Group {
                if selected {
                    VStack(spacing: 1) {
                        slider(thumbOffset: 2.8, delay: 0.01)
                        slider(thumbOffset: -2.8, delay: 0.04)
                        slider(thumbOffset: 2.8, delay: 0.07)
                    }
                } else {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 16, weight: .medium))
                }
            }
            .frame(width: 36, height: 36)
            .foregroundStyle(selected ? Color.white : .primary)
            .background(selected ? Color.boom : Color.clear, in: Circle())
            .contentShape(Circle())
        }
        .buttonStyle(ReaderPressStyle())
        .accessibilityLabel("阅读设置")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help("阅读设置")
        .onChange(of: selected) { _, isSelected in
            if isSelected && !reduceMotion { activation &+= 1 }
        }
    }

    private func slider(thumbOffset: CGFloat, delay: Double) -> some View {
        ZStack {
            Capsule().frame(width: 16, height: 1.5)
            Capsule().frame(width: 5.4, height: 3.9).offset(x: thumbOffset)
        }
        .keyframeAnimator(initialValue: 0.0, trigger: activation) { [selected, reduceMotion] row, offset in
            row.offset(x: selected && !reduceMotion ? offset : 0)
        } keyframes: { _ in
            LinearKeyframe(0, duration: delay)
            CubicKeyframe(1.8, duration: 0.06)
            CubicKeyframe(-0.9, duration: 0.08)
            CubicKeyframe(0, duration: 0.08)
        }
    }
}

enum ReaderToolbarMotion {
    case transform(scale: CGFloat = 1, x: CGFloat = 0, y: CGFloat = 0)
    case sparkle

    @ViewBuilder func apply(to label: some View, activation: Int) -> some View {
        switch self {
        case .transform(let scale, let x, let y):
            label.keyframeAnimator(initialValue: 0.0, trigger: activation) { content, progress in
                content
                    .scaleEffect(1 + (scale - 1) * progress)
                    .offset(x: x * progress, y: y * progress)
            } keyframes: { _ in
                CubicKeyframe(1, duration: 0.09)
                CubicKeyframe(0, duration: 0.16)
            }
        case .sparkle:
            label.symbolEffect(.bounce.up.byLayer, options: .nonRepeating, value: activation)
        }
    }
}

struct ReaderToolbarButton<Label: View>: View {
    var motion: ReaderToolbarMotion? = nil
    var pressOffset: CGFloat = 0
    let action: () -> Void
    @ViewBuilder var label: () -> Label
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var activation = 0

    var body: some View {
        Button {
            if motion != nil && !reduceMotion { activation &+= 1 }
            action()
        } label: {
            if let motion, !reduceMotion {
                motion.apply(to: label(), activation: activation)
                    .contentShape(Capsule())
            } else {
                label()
            }
        }
        .buttonStyle(ReaderPressStyle(horizontalOffset: pressOffset))
    }
}

struct ReaderPressStyle: ButtonStyle {
    var horizontalOffset: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        let label = configuration.label
            .background(Color.primary.opacity(configuration.isPressed ? 0.12 : 0), in: Capsule())
        if horizontalOffset != 0 && !reduceMotion {
            label
                .animation(.easeOut(duration: 0.10)) { content in
                    content.offset(x: configuration.isPressed ? horizontalOffset : 0)
                }
                .contentShape(Capsule())
        } else {
            label
        }
    }
}

struct ReaderOptions: View {
    static let autoTurnRange = 1...300

    @Binding var mode: DisplayMode
    @Binding var direction: PageDirection
    @Binding var separateCover: Bool
    @Binding var fit: PaperFit
    @Binding var scrollAlignment: ReaderScrollAlignment
    @Binding var scrollWidth: Double
    @Binding var background: PaperColor
    @Binding var brightness: Double
    @Binding var showPageNumbers: Bool
    @Binding var coverBlur: CoverBlurTone
    @Binding var autoTurnEnabled: Bool
    @Binding var autoTurnSeconds: Int
    let openPaper: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("paperSimulation") private var paperEnabled = true

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            option("阅读模式") {
                ReaderSegments(label: "阅读模式", selection: $mode, options: DisplayMode.allCases.map { ($0, $0.title) })
            }
            if mode == .scrolling {
                option("页面位置") {
                    ReaderSegments(label: "页面位置", selection: $scrollAlignment,
                                   options: ReaderScrollAlignment.allCases.map { ($0, $0.rawValue) })
                }
                HStack(spacing: 10) {
                    Text("页面宽度").miFont(13, .medium).fixedSize()
                    Slider(value: $scrollWidth, in: ReaderScrollColumn.widthRange, step: 0.05)
                        .accessibilityLabel("页面宽度")
                    Text(ReaderScrollColumn.clampedWidth(scrollWidth), format: .percent.precision(.fractionLength(0)))
                        .miFont(12).monospacedDigit().foregroundStyle(.secondary)
                        .frame(width: 42, alignment: .trailing)
                }
            }
            Divider()
            if mode != .scrolling {
                option("翻页动画") {
                    AnimationPicker()
                }
                .preferenceReveal()
                if reduceMotion {
                    Text("已开启系统「减少动态效果」，翻页时直接切换。").miFont(11).foregroundStyle(.secondary)
                }
                option("阅读方向") {
                    ReaderSegments(label: "阅读方向", selection: $direction,
                                   options: PageDirection.allCases.map { ($0, $0.rawValue) })
                }
                .preferenceReveal()
            }
            MangaMonochromeControls(separateCover: mode == .spread || mode == .automatic ? $separateCover : nil)
            Divider()
            if mode != .scrolling {
                option("页面大小") {
                    ReaderSegments(label: "页面大小", selection: $fit, options: PaperFit.allCases.map { ($0, $0.rawValue) })
                }
                .preferenceReveal()
            }
            BackgroundPicker(background: $background)
            VStack(alignment: .leading, spacing: 8) {
                Toggle("显示页码", isOn: $showPageNumbers).toggleStyle(.switch).controlSize(.small)
                if showPageNumbers {
                    ReaderPageNumberControls()
                }
            }
            HStack(spacing: 10) {
                Text("亮度").miFont(13, .medium).fixedSize()
                Slider(value: $brightness, in: ReaderBrightness.range)
                    .accessibilityLabel("阅读亮度")
                Text(brightness, format: .percent.precision(.fractionLength(0)))
                    .miFont(12).monospacedDigit().foregroundStyle(.secondary)
                    .frame(width: 42, alignment: .trailing)
            }
            option("封面模糊背景") {
                ReaderSegments(label: "封面模糊背景", selection: $coverBlur,
                               options: CoverBlurTone.allCases.map { ($0, $0.title) })
            }
            Text("在每卷第 1 页生效。双页模式需开启「封面单独显示」。")
                .miFont(11).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .padding(.top, -7)
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Toggle("自动翻页", isOn: $autoTurnEnabled)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                if autoTurnEnabled {
                    HStack(spacing: 6) {
                        Text("翻页间隔").miFont(13, .medium)
                        Spacer()
                        TextField("翻页间隔（秒）", value: $autoTurnSeconds, format: .number)
                            .labelsHidden()
                            .multilineTextAlignment(.trailing)
                            .frame(width: 48)
                        Text("秒").foregroundStyle(.secondary)
                        Stepper("调整翻页间隔", value: $autoTurnSeconds, in: Self.autoTurnRange)
                            .labelsHidden()
                    }.controlSize(.small).preferenceReveal()
                }
            }
            .animatePreferenceReveal(autoTurnEnabled)
            Divider()
            option("阅读手势") { ReaderGestureControls() }
            Divider()
            Button(action: openPaper) {
                HStack {
                    Image(systemName: "book.pages")
                    Text(LocalizedStringKey(ReaderPanel.paper.rawValue)).miFont(13, .medium)
                    Spacer()
                    Text(LocalizedStringKey(paperEnabled ? "已开启" : "已关闭")).foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                }
                .frame(minHeight: 32).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
        .animatePreferenceReveal(mode)
    }

    private func option<Content: View>(_ label: String, @ViewBuilder _ control: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(LocalizedStringKey(label)).miFont(13, .medium).accessibilityHidden(true)
            control().fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity)
        }
    }
}

struct MangaMonochrome: DynamicProperty {
    @AppStorage("mangaMonochromeEnabled") var enabled = false
    @AppStorage("mangaMonochromeStrength") var strength = 0.20

    var adjustment: Double? { enabled ? strength : nil }
}

struct MangaMonochromeEffect: ViewModifier {
    let strength: Double?

    @ViewBuilder func body(content: Content) -> some View {
        if let strength {
            content.saturation(0).contrast(1 + 2 * min(1, max(0, strength)))
        } else {
            content
        }
    }
}

struct MangaMonochromeControls: View {
    var separateCover: Binding<Bool>? = nil
    private var monochrome = MangaMonochrome()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 16) {
                Toggle("黑白漫模式", isOn: monochrome.$enabled)
                if let separateCover {
                    Toggle("封面单独显示", isOn: separateCover)
                        .preferenceReveal()
                }
            }.toggleStyle(.switch).controlSize(.small)
            if monochrome.enabled {
                HStack(spacing: 10) {
                    Text("对比度").fixedSize()
                    Slider(value: monochrome.$strength, in: 0...1).accessibilityLabel("对比度")
                    Text(monochrome.strength, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit().foregroundStyle(.secondary)
                        .frame(width: 40, alignment: .trailing)
                }.miFont(12).preferenceReveal()
            }
        }
        .animatePreferenceReveal(monochrome.enabled)
    }

}

struct BackgroundPicker: View {
    @Binding var background: PaperColor

    var body: some View {
        HStack(spacing: 9) {
            Text("背景颜色").miFont(13, .medium)
            Spacer(minLength: 2)
            ForEach(PaperColor.allCases, id: \.self) { swatch in
                let selected = swatch == background
                Button { background = swatch } label: {
                    Circle().fill(swatch.color)
                        .overlay(Circle().strokeBorder(.primary.opacity(0.22)))
                        .padding(3)
                        .overlay(Circle().strokeBorder(selected ? Color.boom : .clear, lineWidth: 2))
                        .overlay {
                            if selected {
                                Image(systemName: "checkmark").font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(swatch.scheme == .dark ? Color.white : .black)
                            }
                        }
                        .frame(width: 32, height: 32)
                        .contentShape(Circle())
                }
                .accessibilityLabel(LocalizedStringKey(swatch.rawValue)).help(LocalizedStringKey(swatch.rawValue))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.buttonStyle(.plain)
    }
}

struct VolumePicker: View {
    let book: Book
    let volumeID: UUID
    let choose: (Volume) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(book.volumes) { item in
                        let active = item.id == volumeID
                        Button { choose(item) } label: {
                            HStack(spacing: 12) {
                                Cover(volume: item).frame(width: 34, height: 48)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(book.label(item)).miFont(13, .semibold)
                                    Text(item.name).miFont(11).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 2)
                                if active { Image(systemName: "checkmark").foregroundStyle(Color.boom) }
                                else { Text(item.completed ? "已读" : "\(item.count) 页" as LocalizedStringKey).miFont(11).foregroundStyle(.secondary) }
                            }
                            .padding(7)
                            .background(active ? Color.boom.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 12))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(active ? .isSelected : [])
                        .id(item.id)
                    }
                }
            }.onAppear { proxy.scrollTo(volumeID, anchor: .center) }
        }
    }
}

struct ReaderZoomLabel: View, Animatable {
    var scale: CGFloat

    var animatableData: CGFloat {
        get { scale }
        set { scale = newValue }
    }

    var body: some View {
        Text(Double(scale).formatted(.percent.precision(.fractionLength(0))))
    }
}

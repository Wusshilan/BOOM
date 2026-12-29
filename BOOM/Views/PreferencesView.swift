import SwiftUI

struct PreferencesView: View {
    enum Section: String, CaseIterable {
        case general = "通用", library = "书库", cloud = "云同步", reading = "阅读", about = "关于"

        var symbol: String {
            switch self {
            case .general: "gearshape"
            case .library: "books.vertical"
            case .cloud: "cloud"
            case .reading: "book"
            case .about: "info.circle"
            }
        }
    }

    @State private var section: Section = .general
    @State private var aboutPage: AboutPage?
    @State private var scrollReset = 0
    @AppStorage("appIcon") private var icon = AppIcon.dots
    @Environment(\.colorScheme) private var scheme
    private let version: String? = {
        guard let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else { return nil }
        guard let revision = Bundle.main.object(forInfoDictionaryKey: "BOOMReleaseRevision") as? String else { return version }
        return "\(version) (\(revision))"
    }()
    private let rowHeight: CGFloat = 37
    private let rowSpacing: CGFloat = 5

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                Text("设置").miFont(19, .semibold).padding(.leading, 14).frame(height: 40)
                    .padding(.bottom, 10)
                sectionList
                Spacer()
                HStack(spacing: 9) {
                    Image(nsImage: icon.image).resizable().frame(width: 32, height: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("BOOM!").font(.system(size: 13, weight: .bold, design: .rounded))
                        if let version {
                            Text("版本 \(version)").miFont(10).foregroundStyle(.secondary)
                        }
                    }
                }.padding(.leading, 10).padding(.bottom, 6)
            }
            .padding(.horizontal, 12).padding(.vertical, 16).frame(width: 174)
            Divider()
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    if aboutPage != nil {
                        Button { openAboutPage(nil) } label: {
                            Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold))
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.glass).buttonBorderShape(.circle)
                        .help("返回关于").accessibilityLabel("返回关于")
                    }
                    PanelTitle(aboutPage?.rawValue ?? section.rawValue, showsCloseButton: aboutPage == nil)
                }
                .frame(height: 40)
                .padding(.horizontal, 24).padding(.top, 16).padding(.bottom, 8)
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            switch section {
                            case .general:
                                GeneralPreferences()
                                AppearancePreferences()
                                Text("快捷键").miFont(14, .semibold).padding(.leading, 4)
                                ShortcutGuide()
                            case .library:
                                LibraryPreferences()
                            case .cloud:
                                CloudPreferences()
                            case .reading:
                                ReadingPreferences()
                                PreferenceGroup("纸张效果") {
                                    PaperOptions(mode: .spread)
                                    Text("书脊阴影和纸面弧度仅用于双页模式。")
                                        .miFont(12).foregroundStyle(.secondary)
                                }
                            case .about:
                                if let aboutPage {
                                    AboutDetail(page: aboutPage)
                                } else {
                                    AboutPreferences(icon: icon, version: version, openPage: openAboutPage)
                                }
                            }
                        }
                        .miFont(13)
                        .toggleStyle(.switch).controlSize(.small)
                        .padding(.horizontal, 24).padding(.top, 8).padding(.bottom, 24)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .id("preferences-top")
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .onChange(of: scrollReset) {
                        proxy.scrollTo("preferences-top", anchor: .top)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background((scheme == .dark ? Color.black : Color.white).opacity(scheme == .dark ? 0.21 : 0.46))
        }
    }

    private var sectionList: some View {
        VStack(alignment: .leading, spacing: rowSpacing) {
            ForEach(Section.allCases, id: \.self) { item in
                let selected = item == section
                Button { select(item, reopening: true) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: item.symbol).font(.system(size: 15, weight: .medium))
                            .frame(width: 21)
                        Text(LocalizedStringKey(item.rawValue)).miFont(14, selected ? .semibold : .regular)
                            .lineLimit(1)
                    }
                    .foregroundStyle(selected ? Color.white : .primary)
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, alignment: .leading).frame(height: rowHeight)
                    .background(selected ? Color.boom : .clear, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(ReaderPressStyle())
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .contentShape(Rectangle())
        .highPriorityGesture(
            DragGesture(minimumDistance: 6)
                .onChanged { drag in
                    let sections = Section.allCases
                    let step = rowHeight + rowSpacing
                    let y = drag.location.y
                    guard y >= 0, y < step * CGFloat(sections.count) - rowSpacing else { return }
                    select(sections[Int(y / step)])
                }
        )
    }

    private func select(_ item: Section, reopening: Bool = false) {
        guard section != item || (reopening && aboutPage != nil) else { return }
        withTransaction(Transaction(animation: nil)) {
            section = item
            aboutPage = nil
            scrollReset += 1
        }
    }

    private func openAboutPage(_ page: AboutPage?) {
        withTransaction(Transaction(animation: nil)) {
            aboutPage = page
            scrollReset += 1
        }
    }
}

private struct GeneralPreferences: View {
    @AppStorage(AppLanguage.storageKey) private var language = AppLanguage.system

    var body: some View {
        PreferenceGroup("语言") {
            Picker("应用语言", selection: $language) {
                ForEach(AppLanguage.allCases, id: \.self) { option in
                    Text(verbatim: option.title).tag(option)
                }
            }
            .pickerStyle(.menu)
        }
    }
}

struct PreferenceGroup<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    init(_ title: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(LocalizedStringKey(title)).miFont(13, .semibold).padding(.leading, 4)
            VStack(alignment: .leading, spacing: 11, content: content)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.vertical, 14)
                .background(.primary.opacity(0.048), in: RoundedRectangle(cornerRadius: 16))
        }
    }
}

private struct AboutPreferences: View {
    let icon: AppIcon
    let version: String?
    let openPage: (AboutPage) -> Void

    private let email = "chiyentse@icloud.com"
    private let githubURL = URL(string: "https://github.com/Wusshilan")
    private let xiaohongshuURL = URL(string: "https://xhslink.com/o/7cFUoGPXedX")
    private let websiteURL = URL(string: "https://boom.fontsopen.com/")

    var body: some View {
        HStack(spacing: 14) {
            Image(nsImage: icon.image).resizable().scaledToFit().frame(width: 64, height: 64)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("BOOM!").font(.system(size: 24, weight: .bold, design: .rounded))
                if let version {
                    Text(verbatim: "Version \(version)").foregroundStyle(.secondary)
                }
            }
        }

        PreferenceGroup("开发者") {
            HStack {
                Text("作者")
                Spacer(minLength: 12)
                Text("Ryan Gee")
            }
            Divider()
            HStack {
                Text("联系邮箱")
                Spacer(minLength: 12)
                if let destination = URL(string: "mailto:\(email)") {
                    Link(email, destination: destination).help("打开邮件应用")
                }
            }
            Divider()
            HStack(spacing: 14) {
                Text("个人主页")
                Spacer(minLength: 12)
                if let githubURL { Link("GitHub", destination: githubURL) }
                if let xiaohongshuURL { Link("小红书", destination: xiaohongshuURL) }
            }
            Divider()
            pageLink(.support)
        }

        PreferenceGroup("应用信息") {
            HStack {
                Label("官方网站", systemImage: "globe")
                Spacer()
                if let websiteURL {
                    Link("boom.fontsopen.com", destination: websiteURL)
                }
            }
            ForEach(AboutPage.allCases.filter { $0 != .support }, id: \.self) { destination in
                Divider()
                pageLink(destination)
            }
        }

        DeveloperCard()
            .frame(maxWidth: .infinity)
            .padding(.top, 16)

        Text(verbatim: "Copyright © 2026 Ryan Gee. All rights reserved.")
            .miFont(11)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
    }

    private func pageLink(_ destination: AboutPage) -> some View {
        Button { openPage(destination) } label: {
            HStack {
                Label(LocalizedStringKey(destination.rawValue), systemImage: destination.symbol)
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct AppearancePreferences: View {
    @AppStorage("appIcon") private var icon = AppIcon.dots
    @AppStorage("appTheme") private var theme = AppTheme.system
    @AppStorage("interfaceScale") private var scale = ReaderScale.standard
    @AppStorage("fontScale") private var fontScale = ReaderScale.standard
    @AppStorage(LiquidGlassMode.storageKey) private var glassMode = LiquidGlassMode.system
    @AppStorage(LiquidGlassMode.strengthKey) private var glassStrength = LiquidGlassMode.defaultStrength
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var pendingScale: Double?

    private var interfaceScale: Binding<Double> {
        Binding(get: { pendingScale ?? scale }, set: { value in
            if pendingScale == nil { scale = value }
            else { pendingScale = value }
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("应用图标").miFont(13, .semibold).padding(.leading, 4)
            HStack(spacing: 10) {
                ForEach(AppIcon.allCases, id: \.self) { item in
                    let selected = item == icon
                    let shape = RoundedRectangle(cornerRadius: 12)
                    Button { icon = item } label: {
                        Image(nsImage: item.image).resizable().scaledToFit()
                            .frame(width: 36, height: 36)
                            .frame(width: 48, height: 48)
                            .background(selected ? Color.boom.opacity(0.09) : .primary.opacity(0.048), in: shape)
                            .overlay(shape.strokeBorder(selected ? Color.boom : .clear, lineWidth: 2))
                            .contentShape(shape)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(LocalizedStringKey(item.title))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        PreferenceGroup("界面显示") {
            segments("外观模式", $theme, AppTheme.allCases)
            Divider()
            segments("液态玻璃", $glassMode, LiquidGlassMode.allCases)
            if glassMode == .custom {
                VStack(alignment: .leading, spacing: 11) {
                    Slider(value: $glassStrength, in: 0...1, step: 0.05) {
                        Text("玻璃效果强度")
                    } minimumValueLabel: {
                        Text("柔和").foregroundStyle(.secondary)
                    } maximumValueLabel: {
                        Text("鲜明").foregroundStyle(.secondary)
                    }
                    .accessibilityValue(glassStrength.formatted(.percent.precision(.fractionLength(0))))
                    .disabled(reduceTransparency)
                    glassPreview
                }
                .preferenceReveal()
            }
            Divider()
            scaleRow("界面比例", interfaceScale, ReaderScale.interface, onEditingChanged: editInterfaceScale)
            scaleRow("字体大小", $fontScale, ReaderScale.text)
            Divider()
            HStack {
                Text("继续阅读").miFont(16, .semibold)
                Text("字号预览").miFont(11).foregroundStyle(.secondary)
            }
        }
        .animatePreferenceReveal(glassMode)
    }

    private var glassPreview: some View {
        Text("玻璃效果预览")
            .miFont(12, .medium)
            .padding(.horizontal, 14).padding(.vertical, 7)
            .boomGlassEffect(in: Capsule())
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(
                LinearGradient(colors: [.boom.opacity(0.65), .primary.opacity(0.1), .blue.opacity(0.55)],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 12)
            )
            .accessibilityHidden(true)
    }

    private func editInterfaceScale(_ editing: Bool) {
        // Keep the slider's coordinate space fixed until the pointer is released.
        if editing {
            pendingScale = scale
        } else if let pendingScale {
            scale = pendingScale
            self.pendingScale = nil
        }
    }

    private func scaleRow(_ label: String, _ value: Binding<Double>, _ range: ClosedRange<Double>,
                          onEditingChanged: @escaping (Bool) -> Void = { _ in }) -> some View {
        HStack(spacing: 16) {
            Text(LocalizedStringKey(label)).fixedSize()
            Slider(value: value, in: range, step: 0.05, onEditingChanged: onEditingChanged)
                .accessibilityLabel(LocalizedStringKey(label))
                .accessibilityValue(value.wrappedValue.formatted(.percent.precision(.fractionLength(0))))
            Text(value.wrappedValue, format: .percent.precision(.fractionLength(0)))
                .monospacedDigit().foregroundStyle(.secondary).frame(width: 60, alignment: .trailing)
            Button { value.wrappedValue = ReaderScale.standard } label: {
                Image(systemName: "arrow.counterclockwise").frame(width: 18, height: 18)
            }.buttonStyle(.glass).buttonBorderShape(.circle).disabled(value.wrappedValue == ReaderScale.standard)
                .help("\(AppText.string("还原")) · \(AppText.string(label))").accessibilityLabel("\(AppText.string("还原")) · \(AppText.string(label))")
        }
    }
}

private func segments<T: RawRepresentable & Equatable>(_ title: String, _ selection: Binding<T>, _ items: [T]) -> some View where T.RawValue == String {
    HStack {
        Text(LocalizedStringKey(title)).fixedSize()
        Spacer()
        ReaderSegments(label: title, selection: selection, options: items.map { ($0, $0.rawValue) }).fixedSize()
    }
}

private func switchRow(_ title: String, isOn: Binding<Bool>) -> some View {
    Toggle(isOn: isOn) {
        Text(LocalizedStringKey(title)).frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct LibraryPreferences: View {
    @AppStorage("startPage") private var startPage = StartPage.last
    @AppStorage("sort") private var sort = "最近添加"
    @AppStorage("list") private var list = false
    @AppStorage(Preferences.showComicImprintsKey) private var showComicImprints = true
    @AppStorage("volumeGrid") private var grid = true
    @AppStorage("volumeLayoutButtonStyle") private var layoutButtonStyle = VolumeLayoutButtonStyle.icon
    @AppStorage("volumeDescending") private var descending = false
    @AppStorage("disableSearchHistory") private var privateSearch = false

    var body: some View {
        PreferenceGroup("启动与搜索") {
            segments("启动页面", $startPage, StartPage.allCases)
            Divider()
            switchRow("保存近期搜索记录", isOn: $privateSearch.inverted)
        }
        ReadingStatisticsPreferences()
        PreferenceGroup("书库显示") {
            HStack {
                Text("作品排序")
                Spacer()
                ReaderSegments(label: "作品排序", selection: $sort,
                               options: Preferences.sortOptions.map { ($0, $0) }).fixedSize()
            }
            Divider()
            HStack {
                Text("显示方式")
                Spacer()
                ReaderSegments(label: "显示方式", selection: $list, options: [(false, "封面网格"), (true, "列表")]).fixedSize()
            }
            Divider()
            switchRow("刊物标识", isOn: $showComicImprints)
        }
        PreferenceGroup("分卷目录") {
            HStack {
                Text("目录排列")
                Spacer()
                ReaderSegments(label: "目录排列", selection: $grid, options: [(true, "网格"), (false, "列表")]).fixedSize()
            }
            Divider()
            segments("排列按钮显示", $layoutButtonStyle, VolumeLayoutButtonStyle.allCases)
            Divider()
            switchRow("倒序显示分卷", isOn: $descending)
        }
    }
}

private struct ReadingStatisticsPreferences: View {
    @AppStorage(ReadingStatisticsModule.orderKey) private var statisticsOrder = ""

    var body: some View {
        let modules = ReadingStatisticsModule.ordered(from: statisticsOrder)
        PreferenceGroup("首页阅读统计排序") {
            ForEach(modules.indices, id: \.self) { index in
                if index > 0 { Divider() }
                let module = modules[index]
                HStack {
                    Text(LocalizedStringKey(module.title))
                    Spacer()
                    Button { move(module, by: -1) } label: {
                        Label("上移", systemImage: "arrow.up").labelStyle(.iconOnly)
                    }
                    .help("上移")
                    .disabled(index == modules.startIndex)
                    Button { move(module, by: 1) } label: {
                        Label("下移", systemImage: "arrow.down").labelStyle(.iconOnly)
                    }
                    .help("下移")
                    .disabled(index == modules.count - 1)
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(Text(LocalizedStringKey(module.title)))
            }
            Button("恢复默认") { statisticsOrder = "" }
                .disabled(modules == ReadingStatisticsModule.allCases)
        }
    }

    private func move(_ module: ReadingStatisticsModule, by offset: Int) {
        var modules = ReadingStatisticsModule.ordered(from: statisticsOrder)
        guard let index = modules.firstIndex(of: module), modules.indices.contains(index + offset) else { return }
        modules.swapAt(index, index + offset)
        statisticsOrder = modules.map(\.rawValue).joined(separator: ",")
    }
}

struct NewComicPreferences: View {
    @Environment(\.controlSize) private var size
    @AppStorage("defaultMode") private var mode = DisplayMode.single
    @AppStorage("defaultDirection") private var direction = ReadingDirection.automatic
    @AppStorage("defaultSeparateCover") private var separateCover = true

    var body: some View {
        HStack {
            Text("阅读模式")
            Spacer()
            ReaderSegments(label: "阅读模式", selection: $mode,
                           options: DisplayMode.allCases.map { ($0, $0.title) }, compact: size == .small).fixedSize()
        }
        Picker("默认阅读方向", selection: $direction) {
            ForEach(ReadingDirection.allCases, id: \.self) { option in
                Text(LocalizedStringKey(option.rawValue)).tag(option)
            }
        }
        .pickerStyle(.menu)
        switchRow("双页时单独显示封面", isOn: $separateCover)
        Text("默认方向用于新导入的漫画。「自动」沿用文件中的方向。已入库的漫画可在阅读器里单独调整。")
            .miFont(size == .small ? 11 : 12).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

struct ReadingHabits: View {
    @AppStorage("hideReaderControls") private var hideControls = false
    @AppStorage("idleMinutes") private var idle = 5

    var body: some View {
        switchRow("进入阅读器时隐藏工具栏", isOn: $hideControls)
        Divider()
        HStack {
            Text("无操作后暂停计时")
            Spacer()
            Picker("无操作后暂停计时", selection: $idle) {
                ForEach(Preferences.idleMinutes, id: \.self) { Text("\($0) 分钟").tag($0) }
            }.labelsHidden().fixedSize().controlSize(.regular)
        }
    }
}

private struct ReadingPreferences: View {
    @AppStorage("paperColor") private var background = PaperColor.ink
    @AppStorage("pageFit") private var fit = PaperFit.fit
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        PreferenceGroup("页面与翻页") {
            BackgroundPicker(background: $background)
            Divider()
            MangaMonochromeControls()
            Divider()
            segments("页面大小", $fit, PaperFit.allCases)
            Divider()
            HStack {
                Text("翻页动画")
                Spacer()
                AnimationPicker().fixedSize()
            }
            if reduceMotion {
                Text("系统已开启「减少动态效果」，翻页时直接切换。").miFont(11).foregroundStyle(.secondary)
            }
        }
        PreferenceGroup("新导入的漫画") { NewComicPreferences() }
        PreferenceGroup("阅读习惯") { ReadingHabits() }
        PreferenceGroup("阅读手势") { ReaderGestureControls() }
    }
}

private struct ShortcutGuide: View {
    var body: some View {
        PreferenceGroup("导航") {
            row("打开设置", "⌘ ,")
            row("导入漫画", "⌘ O")
            row("首页", "⌘ 1")
            row("书库", "⌘ 2")
            row("搜索", "⌘ F")
        }
        PreferenceGroup("单页与双页阅读") {
            row("向左或向右翻页", "←  →")
            row("下一页", "空格")
            row("放大或缩小", "+  −")
            row("还原缩放", "0")
            row("关闭面板或退出阅读", "Esc")
            Divider()
            Text("拖动页角预览翻页，轻点画面中央显示或隐藏工具栏。")
                .miFont(12).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(_ title: String, _ key: String) -> some View {
        HStack {
            Text(LocalizedStringKey(title))
            Spacer()
            Text(LocalizedStringKey(key)).miFont(12, .medium).padding(.horizontal, 10).frame(minWidth: 44, minHeight: 24)
                .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
        }
    }
}

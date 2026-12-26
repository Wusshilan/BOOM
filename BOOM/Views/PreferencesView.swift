import SwiftUI

struct PreferencesView: View {
    enum Section: String, CaseIterable {
        case appearance = "外观", library = "书库", cloud = "云盘", reading = "阅读", paper = "纸张", shortcuts = "快捷键"
        case about = "关于"

        var symbol: String {
            switch self {
            case .appearance: "paintpalette"
            case .library: "books.vertical"
            case .cloud: "cloud"
            case .reading: "book"
            case .paper: "doc.richtext"
            case .shortcuts: "keyboard"
            case .about: "info.circle"
            }
        }
    }

    @State var section: Section = .appearance
    @AppStorage("appIcon") private var icon = AppIcon.dots
    @Environment(\.colorScheme) private var scheme
    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                Text("设置").miFont(19, .semibold).padding(.leading, 14).frame(height: 40)
                    .padding(.bottom, 10)
                ForEach(Section.allCases, id: \.self) { item in
                    let selected = item == section
                    Button { section = item } label: {
                        HStack(spacing: 10) {
                            Image(systemName: item.symbol).font(.system(size: 15, weight: .medium))
                                .frame(width: 21)
                            Text(item.rawValue).miFont(14, selected ? .semibold : .regular)
                        }
                        .foregroundStyle(selected ? Color.white : .primary)
                        .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 37, alignment: .leading)
                        .background(selected ? Color.boom : .clear, in: Capsule())
                        .contentShape(Capsule())
                    }.buttonStyle(ReaderPressStyle())
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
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
            .padding(.horizontal, 12).padding(.vertical, 16).frame(width: 157)
            Divider()
            VStack(spacing: 0) {
                PanelTitle(section.rawValue).frame(height: 40)
                    .padding(.horizontal, 24).padding(.top, 16).padding(.bottom, 8)
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        switch section {
                        case .appearance: AppearancePreferences()
                        case .library: LibraryPreferences()
                        case .cloud: CloudPreferences()
                        case .reading: ReadingPreferences()
                        case .paper:
                            PreferenceGroup("纸张效果") {
                                PaperOptions(mode: .spread)
                            }
                            Text("书脊阴影和纸面弧度仅用于双页模式。")
                                .miFont(12).foregroundStyle(.secondary)
                        case .shortcuts: ShortcutGuide()
                        case .about: AboutPreferences(icon: icon, version: version)
                        }
                    }
                    .miFont(13)
                    .toggleStyle(.switch).controlSize(.small)
                    .padding(.horizontal, 24).padding(.top, 8).padding(.bottom, 24)
                }
                .scrollBounceBehavior(.basedOnSize)
                .id(section)
            }
            .background((scheme == .dark ? Color.black : Color.white).opacity(scheme == .dark ? 0.21 : 0.46))
        }
    }
}

private struct PreferenceGroup<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    init(_ title: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).miFont(13, .semibold).padding(.leading, 4)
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

    private let email = "chiyentse@icloud.com"
    private let githubURL = URL(string: "https://github.com/Wusshilan")
    private let xiaohongshuURL = URL(string: "https://xhslink.com/o/7cFUoGPXedX")

    private struct Release {
        let version: String
        let changes: [String]
    }

    private static let releases = [
        Release(version: "0.1.6", changes: [
            "更新「关于」页的版本显示，新增 GitHub 和小红书主页链接。",
        ]),
        Release(version: "0.1", changes: [
            "支持拖入本地漫画，按作品和分卷整理书库。",
            "支持单页、双页和竖向滚动阅读，以及仿真翻页。",
            "在首页查看续读位置、阅读历史、统计和热力图。",
            "支持通过 WebDAV 导入漫画和同步书库。",
            "新增「关于」页，集中显示版本、联系方式和更新日志。",
        ]),
    ]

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
        }

        PreferenceGroup("更新日志") {
            ForEach(Self.releases, id: \.version) { release in
                VStack(alignment: .leading, spacing: 6) {
                    Text("版本 \(release.version)").miFont(13, .semibold)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(release.changes, id: \.self) { change in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("•").accessibilityHidden(true)
                            Text(change).fixedSize(horizontal: false, vertical: true)
                        }
                        .foregroundStyle(.secondary)
                    }
                }
            }
        }

        Text(verbatim: "Copyright © 2026 Ryan Gee. All rights reserved.")
            .miFont(11)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
    }
}

private struct AppearancePreferences: View {
    @AppStorage("appIcon") private var icon = AppIcon.dots
    @AppStorage("appTheme") private var theme = AppTheme.system
    @AppStorage("interfaceScale") private var scale = ReaderScale.standard
    @AppStorage("fontScale") private var fontScale = ReaderScale.standard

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
                    .accessibilityLabel(item.title)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        PreferenceGroup("界面显示") {
            segments("外观模式", $theme, AppTheme.allCases)
            Divider()
            scaleRow("界面比例", $scale, ReaderScale.interface)
            scaleRow("字体大小", $fontScale, ReaderScale.text)
            Divider()
            HStack {
                Text("继续阅读").miFont(16, .semibold)
                Text("字号预览").miFont(11).foregroundStyle(.secondary)
            }
        }
    }

    private func scaleRow(_ label: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        HStack(spacing: 16) {
            Text(label).fixedSize()
            Slider(value: value, in: range, step: 0.05).accessibilityLabel(label)
                .accessibilityValue(value.wrappedValue.formatted(.percent.precision(.fractionLength(0))))
            Text(value.wrappedValue, format: .percent.precision(.fractionLength(0)))
                .monospacedDigit().foregroundStyle(.secondary).frame(width: 60, alignment: .trailing)
            Button { value.wrappedValue = ReaderScale.standard } label: {
                Image(systemName: "arrow.counterclockwise").frame(width: 18, height: 18)
            }.buttonStyle(.glass).buttonBorderShape(.circle).disabled(value.wrappedValue == ReaderScale.standard)
                .help("还原" + label).accessibilityLabel("还原" + label)
        }
    }
}

private func segments<T: RawRepresentable & Equatable>(_ title: String, _ selection: Binding<T>, _ items: [T]) -> some View where T.RawValue == String {
    HStack {
        Text(title).fixedSize()
        Spacer()
        ReaderSegments(label: title, selection: selection, options: items.map { ($0, $0.rawValue) }).fixedSize()
    }
}

private func switchRow(_ title: String, isOn: Binding<Bool>) -> some View {
    Toggle(isOn: isOn) {
        Text(title).frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct LibraryPreferences: View {
    @AppStorage("startPage") private var startPage = StartPage.last
    @AppStorage("sort") private var sort = "最近添加"
    @AppStorage("list") private var list = false
    @AppStorage("volumeGrid") private var grid = true
    @AppStorage("volumeDescending") private var descending = false
    @AppStorage("disableSearchHistory") private var privateSearch = false

    var body: some View {
        PreferenceGroup("启动与搜索") {
            segments("启动页面", $startPage, StartPage.allCases)
            Divider()
            switchRow("保存近期搜索记录", isOn: $privateSearch.inverted)
        }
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
        }
        PreferenceGroup("分卷目录") {
            HStack {
                Text("目录排列")
                Spacer()
                ReaderSegments(label: "目录排列", selection: $grid, options: [(true, "网格"), (false, "列表")]).fixedSize()
            }
            Divider()
            switchRow("倒序显示分卷", isOn: $descending)
        }
    }
}

private struct ReadingPreferences: View {
    @AppStorage("paperColor") private var background = PaperColor.ink
    @AppStorage("pageFit") private var fit = PaperFit.fit
    @AppStorage("defaultMode") private var mode = DisplayMode.single
    @AppStorage("defaultDirection") private var direction = ReadingDirection.automatic
    @AppStorage("defaultSeparateCover") private var separateCover = true
    @AppStorage("hideReaderControls") private var hideControls = false
    @AppStorage("idleMinutes") private var idle = 5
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
        PreferenceGroup("新导入的漫画") {
            HStack {
                Text("阅读模式")
                Spacer()
                ReaderSegments(label: "阅读模式", selection: $mode,
                               options: DisplayMode.allCases.map { ($0, $0.title) }, compact: true).fixedSize()
            }
            segments("翻页方向", $direction, ReadingDirection.allCases)
            switchRow("双页时单独显示封面", isOn: $separateCover)
            Text("自动方向优先读取文件信息。已有作品可在阅读工具栏中单独调整。")
                .miFont(11).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        PreferenceGroup("阅读习惯") {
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
            Text(title)
            Spacer()
            Text(key).miFont(12, .medium).padding(.horizontal, 10).frame(minWidth: 44, minHeight: 24)
                .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
        }
    }
}

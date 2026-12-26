import SwiftUI

struct OnboardingView: View {
    @Environment(Library.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @AppStorage("appIcon") private var icon = AppIcon.dots
    @AppStorage("paperColor") private var background = PaperColor.ink
    @State private var page = Page.shelf

    private enum Page: Int, CaseIterable {
        case shelf, reader, home, preferences, habits, library

        var isIntroduction: Bool { rawValue < Page.preferences.rawValue }

        var copy: (title: String, emphasis: String, description: String) {
            switch self {
            case .shelf: ("整理你的", "漫画书库", "把漫画拖进 BOOM!，将同一部作品的卷册合在一起，再按喜好分组。")
            case .reader: ("像翻纸书一样", "读漫画", "双页展开，轻拖页角翻页。长按进度条再拖动，就能预览其他页面。")
            case .home: ("从上次那一页", "接着读", "BOOM! 会记住你读到的卷册和页码。在首页点「继续阅读」就能接着看。")
            case .preferences: ("选择漫画的", "默认读法", "这些选项只影响新导入的漫画。已有作品会保留各自的阅读设置。")
            case .habits: ("设置你的", "阅读习惯", "这些设置适用于所有漫画。以后可以在「设置」的「阅读」中修改。")
            case .library: ("把漫画加入", "你的书库", "漫画文件会保留在原处。你也可以把文件夹或文件直接拖到这里。")
            }
        }

        var nextTitle: String {
            switch self {
            case .home: "设置阅读习惯"
            case .library: "稍后添加"
            default: "下一步"
            }
        }
    }

    var body: some View {
        GeometryReader { geo in
            let margin = min(64, geo.size.width * 0.055)
            let width = min(1160, geo.size.width - 2 * margin)
            VStack(spacing: 16) {
                header
                HStack(spacing: width * 0.055) {
                    introduction
                        .frame(width: width * 0.33, alignment: .leading)
                    detail
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .id(page)
                .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: 15)))
                navigation
            }
            .frame(width: width)
            .padding(.top, min(48, geo.size.height * 0.075))
            .padding(.bottom, min(40, geo.size.height * 0.06))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { backdrop }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: icon.image).resizable().frame(width: 38, height: 38)
                .accessibilityHidden(true)
            Text("BOOM!").font(.system(size: 22, weight: .heavy, design: .rounded))
            Spacer()
            if page.isIntroduction {
                Button("跳过介绍") { show(.preferences) }
                    .buttonStyle(.plain).miFont(13, .medium).foregroundStyle(.secondary)
            } else if page != .library {
                Button("跳到书库设置") { show(.library) }
                    .buttonStyle(.plain).miFont(13, .medium).foregroundStyle(.secondary)
            }
        }
    }

    private var introduction: some View {
        let copy = page.copy
        return VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 2) {
                Text(copy.title)
                Text(copy.emphasis).foregroundStyle(Color.boom)
            }
            .miFont(33, .semibold).lineLimit(1).minimumScaleFactor(0.7)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Text(copy.description).miFont(14)
                .foregroundStyle(.secondary).lineSpacing(5)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var detail: some View {
        switch page {
        case .shelf:
            TourScreenshot(name: "Tour-shelf", label: "书库中的作品和卷数",
                           focus: CGRect(x: 545, y: 145, width: 266, height: 444))
        case .reader:
            TourScreenshot(name: "Tour-reader", label: "《秘密战争》第 0 卷第 11 页和阅读进度条",
                           focus: CGRect(x: 482, y: 1173, width: 956, height: 103))
        case .home:
            TourScreenshot(name: "Tour-home", label: "首页的继续阅读和阅读统计",
                           focus: CGRect(x: 198, y: 232, width: 571, height: 329))
        case .preferences, .habits, .library:
            ScrollView {
                if page == .library {
                    importOptions
                } else {
                    VStack(alignment: .leading, spacing: 16) {
                        if page == .preferences {
                            Text("新导入的漫画").miFont(16, .semibold)
                            Divider()
                            NewComicPreferences()
                        } else {
                            BackgroundPicker(background: $background)
                            Divider()
                            ReadingHabits()
                        }
                    }
                    .miFont(14).toggleStyle(.switch).controlSize(.regular)
                    .padding(22)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
                }
            }
            .defaultScrollAnchor(.center, for: .alignment)
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var importOptions: some View {
        let folder = store.libraryFolder
        return VStack(alignment: .leading, spacing: 14) {
            ImportOption(symbol: "folder.badge.gearshape",
                         title: folder == nil ? "设置书库文件夹…" : "更改书库文件夹…",
                         detail: "启动时自动扫描这个文件夹，按子文件夹整理漫画。",
                         action: store.chooseLibraryFolder)
            ImportOption(symbol: "square.and.arrow.down",
                         title: "导入文件夹或文件…",
                         detail: "只导入这次选中的漫画，可多选。不会更改书库文件夹。") {
                store.choose()
            }
            if let folder {
                Text("当前书库文件夹：\(folder.path)")
                    .miFont(12).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).help(folder.path)
            }
        }
    }

    private var navigation: some View {
        HStack(spacing: 14) {
            HStack(spacing: 7) {
                ForEach(Page.allCases, id: \.self) { step in
                    Capsule()
                        .fill(step == page ? Color.boom : .primary.opacity(0.16))
                        .frame(width: step == page ? 24 : 7, height: 7)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isStaticText)
            .accessibilityLabel("第 \(page.rawValue + 1) 步，共 \(Page.allCases.count) 步")
            Spacer()
            if let previous = Page(rawValue: page.rawValue - 1) {
                Button("上一步") { show(previous) }
                    .buttonStyle(.plain).miFont(13, .medium)
                    .keyboardShortcut("[")
            }
            if let next = Page(rawValue: page.rawValue + 1) {
                Button { show(next) } label: {
                    HStack(spacing: 8) {
                        Text(page.nextTitle)
                        Image(systemName: "arrow.right").accessibilityHidden(true)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 4)
                }
                .buttonStyle(.glassCapsuleProminent)
                .keyboardShortcut(.defaultAction)
            } else {
                Button(page.nextTitle) { store.finishOnboarding() }
                    .buttonStyle(.plain).miFont(13, .medium).foregroundStyle(.secondary)
            }
        }.frame(height: 42)
    }

    private func show(_ destination: Page) {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.36)) { page = destination }
    }

    private var backdrop: some View {
        let dark = scheme == .dark
        return ZStack {
            Color(white: dark ? 0.095 : 0.99)
            RadialGradient(colors: [.boom.opacity(dark ? 0.30 : 0.17), .clear],
                           center: UnitPoint(x: 0.82, y: 0.48), startRadius: 16, endRadius: 640)
            Canvas { context, size in
                var dots = Path()
                for y in stride(from: 0, to: size.height, by: 13) {
                    for x in stride(from: size.width * 0.5, to: size.width, by: 13) {
                        dots.addEllipse(in: CGRect(x: x, y: y, width: 3, height: 3))
                    }
                }
                context.fill(dots, with: .color(.boom.opacity(dark ? 0.3 : 0.21)))
            }
            .mask(LinearGradient(colors: [.clear, .black], startPoint: .center, endPoint: .trailing))
        }
    }
}

private struct TourScreenshot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let name: String
    let label: String
    // Detail bounds in the original screenshots, each 1920 pixels wide.
    let focus: CGRect
    @State private var entered = false
    @State private var enlarged = false

    var body: some View {
        let screenshot = Image(name).resizable().interpolation(.high)
        screenshot
            .scaledToFit()
            .overlay(Color.black.opacity(enlarged ? 0.12 : 0))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .shadow(color: .black.opacity(0.14), radius: 22, y: 12)
            .overlay {
                GeometryReader { geo in
                    let scale = geo.size.width / 1920
                    let rect = focus.applying(.init(scaleX: scale, y: scale))
                    screenshot
                        .frame(width: geo.size.width, height: geo.size.height)
                        .offset(x: -rect.minX, y: -rect.minY)
                        .frame(width: rect.width, height: rect.height, alignment: .topLeading)
                        .clipShape(RoundedRectangle(cornerRadius: min(rect.height / 2, 12)))
                        .shadow(color: .black.opacity(enlarged ? 0.28 : 0), radius: 10, y: 5)
                        .scaleEffect(enlarged ? 1.38 : 1)
                        .position(x: rect.midX, y: rect.midY)
                }
            }
            .accessibilityElement(children: .ignore).accessibilityLabel(label).accessibilityAddTraits(.isImage)
            .scaleEffect(entered || reduceMotion ? 1 : 0.93)
            .opacity(entered || reduceMotion ? 1 : 0)
            .task(id: reduceMotion) {
                guard !reduceMotion else { enlarged = false; return }
                withAnimation(.smooth(duration: 0.55)) { entered = true }
                do {
                    try await Task.sleep(for: .milliseconds(850))
                    withAnimation(.spring(duration: 0.55, bounce: 0.17)) { enlarged = true }
                    try await Task.sleep(for: .seconds(2))
                    withAnimation(.smooth(duration: 0.45)) { enlarged = false }
                } catch { return }
            }
    }
}

private struct ImportOption: View {
    let symbol: String
    let title: String
    let detail: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(Color.boom)
                    .frame(width: 40, height: 40)
                    .background(Color.boom.opacity(0.1), in: RoundedRectangle(cornerRadius: 11))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).miFont(15, .semibold)
                    Text(detail).miFont(12).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(hovered ? Color.boom : .secondary)
                    .accessibilityHidden(true)
            }
            .padding(20)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
            .overlay {
                RoundedRectangle(cornerRadius: 18).strokeBorder(Color.boom.opacity(hovered ? 0.7 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

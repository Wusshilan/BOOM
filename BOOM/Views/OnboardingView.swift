import SwiftUI

struct OnboardingView: View {
    @Environment(Library.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @AppStorage("appIcon") private var icon = AppIcon.dots
    @AppStorage("paperColor") private var background = PaperColor.ink
    @State private var page = Page.tour
    @State private var poster = OnboardingPoster.shelf

    private enum Page: Int, CaseIterable {
        case tour, preferences, habits, library

        var copy: (title: String, emphasis: String, description: String) {
            switch self {
            case .tour: ("欢迎来到", "BOOM!", "拖动海报墙浏览封面，点开喜欢的漫画，再看看 BOOM! 的实机界面。")
            case .preferences: ("选择漫画的", "默认读法", "这些选项只影响新导入的漫画。已有作品会保留各自的阅读设置。")
            case .habits: ("设置你的", "阅读习惯", "这些设置适用于所有漫画。以后可以在「设置」的「阅读」中修改。")
            case .library: ("把漫画加入", "你的书库", "漫画文件会保留在原处。你也可以把文件夹或文件直接拖到这里。")
            }
        }

        var nextTitle: LocalizedStringKey {
            switch self {
            case .tour: "开始设置"
            case .library: "稍后添加"
            default: "下一步"
            }
        }
    }

    var body: some View {
        GeometryReader { geo in
            let margin = min(64, geo.size.width * 0.04)
            let width = min(1160, geo.size.width - 2 * margin)
            VStack(spacing: 16) {
                header
                ZStack {
                    HStack(spacing: width * 0.04) {
                        introduction
                            .frame(width: width * 0.30, alignment: .leading)
                        detail
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .id(page)
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: 15)))
                }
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
            if page != .library {
                Button("跳到书库设置") { show(.library) }
                    .buttonStyle(.plain).miFont(13, .medium).foregroundStyle(.secondary)
            }
        }
    }

    private var introduction: some View {
        let copy = page.copy
        return VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 2) {
                Text(LocalizedStringKey(copy.title))
                Text(LocalizedStringKey(copy.emphasis)).foregroundStyle(Color.boom)
            }
            .miFont(33, .semibold).lineLimit(1).minimumScaleFactor(0.7)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Text(LocalizedStringKey(copy.description)).miFont(14)
                .foregroundStyle(.secondary).lineSpacing(5)
                .fixedSize(horizontal: false, vertical: true)
            if page == .tour {
                Image("Tour-\(poster.rawValue)")
                    .resizable().scaledToFit()
                    .clipShape(.rect(cornerRadius: 8))
                    .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.16)) }
                    .accessibilityLabel(poster.title)
            }
        }
    }

    @ViewBuilder private var detail: some View {
        switch page {
        case .tour:
            OnboardingPosterWall(selection: $poster)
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
                         title: folder == nil ? "设置书库文件夹" : "更改书库文件夹",
                         detail: "启动时自动扫描这个文件夹，按子文件夹整理漫画。",
                         action: store.chooseLibraryFolder)
            ImportOption(symbol: "square.and.arrow.down",
                         title: "导入文件夹或文件",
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
                    .buttonStyle(.glassCapsuleProminent).keyboardShortcut(.defaultAction)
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
                    Text(LocalizedStringKey(title)).miFont(15, .semibold)
                    Text(LocalizedStringKey(detail)).miFont(12).foregroundStyle(.secondary)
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

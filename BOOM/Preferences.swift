import AppKit

enum AppIcon: String, CaseIterable {
    case dots = "AppIcon", plain = "Plain"

    var title: String { self == .dots ? "波点版" : "无波点版" }

    private static let images = Dictionary(uniqueKeysWithValues: allCases.compactMap { icon -> (AppIcon, NSImage)? in
        guard let url = Bundle.main.url(forResource: icon.rawValue, withExtension: "icns"),
              let image = NSImage(contentsOf: url) else { return nil }
        return (icon, image)
    })

    var image: NSImage { Self.images[self] ?? NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath) }

    var dockImage: NSImage? {
        // Let macOS render the default icon. A replacement tile needs its own margins.
        guard self == .plain, let artwork = Self.images[self] else { return nil }
        return NSImage(size: NSSize(width: 128, height: 128), flipped: false) { rect in
            artwork.draw(in: rect.insetBy(dx: 12, dy: 12))
            return true
        }
    }
}

enum AppTheme: String, CaseIterable {
    case system = "跟随系统", light = "浅色", dark = "深色"
}

enum StartPage: String, CaseIterable {
    case last = "上次页面", home = "首页", books = "书库", search = "搜索"
}

enum VolumeLayoutButtonStyle: String, CaseIterable {
    case icon = "图标", text = "文字", iconAndText = "图标＋文字"
}

enum ReadingDirection: String, CaseIterable {
    case automatic = "自动", left = "从左向右", right = "从右向左"
    case down = "从上向下", up = "从下向上"
}

enum Preferences {
    static let sortOptions = ["最近添加", "最近阅读", "书名", "手动"]
    static let idleMinutes = [1, 3, 5, 10, 15, 30]

    static var initialTab: SectionTab {
        let defaults = UserDefaults.standard
        let start = defaults.string(forKey: "startPage").flatMap(SectionTab.init(rawValue:))
        let previous = defaults.string(forKey: "section").flatMap(SectionTab.init(rawValue:))
        return start ?? previous ?? .home
    }

    static var idleInterval: TimeInterval {
        let minutes = UserDefaults.standard.integer(forKey: "idleMinutes")
        return TimeInterval((idleMinutes.contains(minutes) ? minutes : 5) * 60)
    }

    static func applyDefaults(to book: inout Book, fileRTL: Bool) {
        let defaults = UserDefaults.standard
        book.mode = defaults.string(forKey: "defaultMode").flatMap(DisplayMode.init(rawValue:)) ?? .single
        let direction = defaults.string(forKey: "defaultDirection").flatMap(ReadingDirection.init(rawValue:)) ?? .automatic
        book.rightToLeft = fileRTL
        book.pageDirection = nil
        if let selected = PageDirection(rawValue: direction.rawValue) { book.readingDirection = selected }
    }
}

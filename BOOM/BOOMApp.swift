import SwiftUI
import Combine

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Library.shared.prepareLibrary()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        Library.shared.scan(urls, fromFinder: true)
        application.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        Library.shared.lockPrivateShelf()
        Library.shared.closeReader()
    }
}

@main
struct BOOMApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @State private var store = Library.shared
    @State private var readerExitRequest = 0
    @AppStorage(AppLanguage.storageKey) private var language = AppLanguage.system

    init() {
        let defaults = UserDefaults.standard
        PageAnimation.migrate(defaults)
        // Older versions scaled text and controls with the same preference.
        if defaults.object(forKey: "fontScale") == nil {
            let previous = defaults.object(forKey: "interfaceScale") as? Double
            defaults.set(previous ?? ReaderScale.standard, forKey: "fontScale")
        }
        if UserDefaults.standard.object(forKey: "paperColor") == nil, let dark = UserDefaults.standard.object(forKey: "blackPaper") as? Bool {
            UserDefaults.standard.set(dark ? "纯黑" : "浅灰", forKey: "paperColor")
        }
    }

    var body: some Scene {
        Window("BOOM!", id: "main") {
            MainView(readerExitRequest: readerExitRequest).environment(store)
                .environment(\.locale, language.locale)
                .frame(minWidth: 820, minHeight: 520)
                .onAppear { NSApp.activate() }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1160, height: 790)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button(AppText.string("从本机添加", locale: language.locale)) { store.choose() }.keyboardShortcut("o")
                    .disabled(store.busy || store.panel != nil || store.privateScreen)
                Button(AppText.string("设置书库文件夹", locale: language.locale)) { store.chooseLibraryFolder() }
                    .disabled(store.busy || store.panel != nil || store.privateScreen)
                Button(AppText.string("从云添加", locale: language.locale)) { store.panel = .cloudImport(nil) }
                    .disabled(store.busy || store.panel != nil || store.privateScreen)
                Button(AppText.string("局域网传书", locale: language.locale)) { store.panel = .localTransfer }
                    .disabled(store.busy || store.panel != nil || store.privateScreen)
            }
            CommandGroup(replacing: .appSettings) {
                Button(AppText.string("设置", locale: language.locale)) { store.panel = .settings }.keyboardShortcut(",")
                    .disabled(store.busy || store.panel != nil || store.privateScreen)
            }
            CommandGroup(after: .help) {
                Button(AppText.string("开始引导", locale: language.locale)) { store.panel = .onboarding }
                    .disabled(store.busy || store.panel != nil || store.privateScreen || store.reading != nil)
            }
            CommandMenu(AppText.string("导航", locale: language.locale)) {
                Group {
                    Button(AppText.string("首页", locale: language.locale)) { navigate(.home) }.keyboardShortcut("1")
                    Button(AppText.string("书库", locale: language.locale)) { navigate(.books) }.keyboardShortcut("2")
                    Button(AppText.string("搜索", locale: language.locale)) { navigate(.search) }.keyboardShortcut("f")
                }.disabled(store.panel?.isOnboarding == true)

            }
        }
    }

    private func navigate(_ tab: SectionTab) {
        store.leavePrivateShelf()
        store.panel = nil
        store.tab = tab
        if tab == .search { store.focusSearch += 1 }
        if store.reading != nil { readerExitRequest += 1 }
    }
}

struct MainView: View {
    @Environment(Library.self) private var store
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("appIcon") private var icon = AppIcon.dots
    @AppStorage("appTheme") private var theme = AppTheme.system
    @State private var targeted = false
    @State private var readerDismissal: CGFloat = 0
    @State private var readerCloseAnimation: UUID?
    @State private var pinchReturnAnimation: UUID?
    let readerExitRequest: Int
    private let clock = Timer.publish(every: 15, on: .main, in: .common).autoconnect()

    var body: some View {
        @Bindable var store = store
        let readerStore = store.privateLibrary ?? store
        let readingLocation = readerStore.reading.flatMap { readerStore.shelf.locate($0) }
        ZStack {
            ZStack {
                let showShelf = readingLocation == nil || readerDismissal > 0 || readerCloseAnimation != nil || pinchReturnAnimation != nil
                if store.privateScreen || showShelf {
                    Group {
                        InterfaceScale {
                            if store.privateScreen { PrivateShelfView() }
                            else { BrowserView() }
                        }
                    }
                        .opacity(showShelf ? 1 : 0)
                        .scaleEffect(reduceMotion ? 1 : (readingLocation == nil ? 1 : 0.97 + 0.03 * readerDismissal))
                        .overlay { Color.black.opacity(readingLocation == nil || reduceMotion ? 0 : 0.22 * (1 - readerDismissal)) }
                        .allowsHitTesting(readingLocation == nil)
                        .accessibilityHidden(readingLocation != nil)
                        .transition(.identity)
                }
                if let at = readingLocation {
                    let book = readerStore.shelf.books[at.book]
                    let volume = book.volumes[at.volume]
                    ReaderView(book: book, volume: volume, pinchCloseProgress: { progress in
                        guard readerStore.reading == volume.id, readerCloseAnimation == nil, !reduceMotion else { return }
                        if progress > 0 {
                            pinchReturnAnimation = nil
                            readerDismissal = progress
                        } else if readerDismissal > 0 {
                            let animation = UUID()
                            pinchReturnAnimation = animation
                            withAnimation(.smooth(duration: 0.24), completionCriteria: .removed) {
                                readerDismissal = 0
                            } completion: {
                                if pinchReturnAnimation == animation { pinchReturnAnimation = nil }
                            }
                        }
                    }, closeReader: { completion in
                        animateReaderClose(volume.id, completion: completion)
                    })
                    .environment(readerStore)
                    .id(book.id)
                    .clipShape(.rect(cornerRadius: reduceMotion ? 0 : 28 * readerDismissal))
                    .scaleEffect(reduceMotion ? 1 : 1 - 0.52 * readerDismissal)
                    .offset(y: reduceMotion ? 0 : 72 * readerDismissal)
                    .shadow(color: .black.opacity(reduceMotion ? 0 : 0.34 * readerDismissal), radius: 32, y: 14)
                    .opacity(1 - (reduceMotion ? readerDismissal : pow(readerDismissal, 4)))
                    .allowsHitTesting(readerCloseAnimation == nil)
                    .transition(.identity)
                    .zIndex(1)
                }
            }
            // Include the title bar in the reader's dismissal clip as well as its content.
            .ignoresSafeArea(.container, edges: .top)
            .disabled(store.panel != nil || store.busy)
            .accessibilityHidden(store.panel != nil || store.busy)
            ZStack {
                if let panel = store.panel, !panel.isOnboarding {
                    Color.black.opacity(0.14).ignoresSafeArea().onTapGesture { dismissPanel() }
                        .transition(reduceMotion ? .identity : .opacity)
                        .zIndex(0)
                }
                if let panel = store.panel {
                    InterfaceScale(minimumSize: panel.minimumLayoutSize) {
                        PanelBody(panel: panel)
                    }
                    .ignoresSafeArea(.container, edges: panel.isOnboarding ? .top : [])
                    .id(panel.id)
                    .disabled(store.busy)
                    .onExitCommand {
                        if store.busy { store.cancelScan() }
                        else if panel.isOnboarding { store.finishOnboarding() }
                        else { dismissPanel() }
                    }
                    .transition(panel.isOnboarding ? (reduceMotion ? .identity : .opacity) :
                                GlassPresentation.transition(reduceMotion: reduceMotion))
                    .zIndex(1)
                }
            }
            .allowsHitTesting(store.panel != nil)
            .animation(GlassPresentation.motion(opening: store.panel != nil, reduceMotion: reduceMotion),
                       value: store.panel?.id)
            ZStack {
                if store.busy {
                    Color.black.opacity(0.12).ignoresSafeArea()
                        .transition(reduceMotion ? .identity : .opacity)
                    HStack(spacing: 20) {
                        ProgressView().controlSize(.small)
                        Text(store.busyLabel)
                        Button("取消") { store.cancelScan() }
                    }
                    .padding(24).boomGlassEffect(in: RoundedRectangle(cornerRadius: 20))
                    .transition(GlassPresentation.transition(reduceMotion: reduceMotion))
                    .zIndex(1)
                }
            }
            .allowsHitTesting(store.busy)
            .animation(GlassPresentation.motion(opening: store.busy, reduceMotion: reduceMotion), value: store.busy)
            if targeted {
                RoundedRectangle(cornerRadius: 20).fill(Color.boom.opacity(0.09))
                    .stroke(Color.boom, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
                    .padding(10).allowsHitTesting(false)
            }
        }
        .background {
            ReaderWindowButtons(isReading: readingLocation != nil)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
        .onChange(of: icon, initial: true) { _, selected in
            NSApp.applicationIconImage = selected.dockImage
        }
        .onChange(of: readerStore.reading) {
            readerCloseAnimation = nil
            pinchReturnAnimation = nil
            readerDismissal = 0
        }
        .onChange(of: reduceMotion) { _, enabled in
            if enabled && readerCloseAnimation == nil {
                pinchReturnAnimation = nil
                readerDismissal = 0
            }
        }
        .onChange(of: readerExitRequest) {
            if let volumeID = readerStore.reading { animateReaderClose(volumeID) }
        }
        .preferredColorScheme(readerStore.reading != nil || theme == .system ? nil : theme == .dark ? .dark : .light)
        .tint(.boom)
        .buttonBorderShape(.capsule)
        .scrollIndicators(.never, axes: [.horizontal, .vertical])
        .readerTypography()
        .dropDestination(for: URL.self) { urls, _ in
            guard !store.busy, !store.privateScreen, !urls.isEmpty else { return false }
            var destination: UUID?
            if case let .book(id) = store.panel { destination = id }
            store.scan(urls, addingTo: destination)
            return true
        } isTargeted: { targeted = $0 }
        .alert("BOOM!", isPresented: Binding(get: { store.message != nil }, set: { if !$0 { store.message = nil } })) {
            Button("好") { store.message = nil }
        } message: { Text(store.message ?? "") }
        .onReceive(clock) { _ in
            readerStore.tick()
            if phase == .active { store.requestSync(automatic: true) }
        }
        .onChange(of: phase, initial: true) { _, _ in setActive() }
        .onChange(of: store.panel?.id) { _, _ in setActive() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didMiniaturizeNotification)) { _ in
            store.lockPrivateShelf()
            store.active = false
            store.tick(pause: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            store.lockPrivateShelf()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in
            store.lockPrivateShelf()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didDeminiaturizeNotification)) { _ in setActive() }
    }

    private func dismissPanel() {
        if case .privateSelection = store.panel, store.privateWorking { return }
        store.panel = nil
    }

    private func animateReaderClose(_ volumeID: UUID, completion: (() -> Void)? = nil) {
        let readerStore = store.privateLibrary ?? store
        guard readerStore.reading == volumeID, readerCloseAnimation == nil else { return }
        let animation = UUID()
        readerCloseAnimation = animation
        pinchReturnAnimation = nil
        withAnimation(reduceMotion ? .easeOut(duration: 0.16) : .smooth(duration: 0.32),
                      completionCriteria: .logicallyComplete) {
            readerDismissal = 1
        } completion: {
            guard readerCloseAnimation == animation, readerStore.reading == volumeID else { return }
            readerStore.closeReader()
            readerCloseAnimation = nil
            readerDismissal = 0
            completion?()
        }
    }

    private func setActive() {
        store.active = phase == .active && store.panel == nil
        if store.active {
            store.input()
            store.requestSync(automatic: true)
        } else { store.tick(pause: true) }
    }
}

private struct ReaderWindowButtons: NSViewRepresentable {
    let isReading: Bool

    func makeNSView(context: Context) -> Observer { Observer() }

    func updateNSView(_ view: Observer, context: Context) {
        view.isReading = isReading
    }

    final class Observer: NSView {
        var isReading = false {
            didSet {
                guard isReading != oldValue else { return }
                updateButtons()
                DispatchQueue.main.async { [weak self] in self?.updateButtons() }
            }
        }
        private var hiddenButtons = Set<NSButton>()
        private var enteringFullScreen = false

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if let window {
                NotificationCenter.default.removeObserver(self, name: nil, object: window)
                restoreButtons()
                enteringFullScreen = false
            }
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(willEnterFullScreen),
                               name: NSWindow.willEnterFullScreenNotification, object: window)
            for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
                center.addObserver(self, selector: #selector(fullScreenDidChange), name: name, object: window)
            }
            center.addObserver(self, selector: #selector(updateButtons), name: NSWindow.didUpdateNotification, object: window)
            updateButtons()
        }

        @objc private func willEnterFullScreen() {
            enteringFullScreen = true
            restoreButtons()
        }

        @objc private func fullScreenDidChange() {
            enteringFullScreen = false
            updateButtons()
        }

        @objc private func updateButtons() {
            guard isReading, let window, !enteringFullScreen, !window.styleMask.contains(.fullScreen) else {
                restoreButtons()
                return
            }
            for type: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
                guard let button = window.standardWindowButton(type), !button.isHidden else { continue }
                hiddenButtons.insert(button)
                button.isHidden = true
            }
        }

        private func restoreButtons() {
            for button in hiddenButtons { button.isHidden = false }
            hiddenButtons.removeAll()
        }
    }
}

extension Color {
    static let boom = Color(red: 0, green: 123 / 255, blue: 242 / 255)
    static let card = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .init(white: 0.16, alpha: 1) : .init(white: 242 / 255, alpha: 1)
    })
}

extension Font {
    static func mi(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        let family = "MiSans-" + (weight == .semibold ? "Demibold" : weight == .medium ? "Medium" : "Regular")
        return NSFont(name: family, size: size) == nil ? .system(size: size, weight: weight) : .custom(family, fixedSize: size)
    }
}

struct Glyph: View {
    var name: String
    init(_ name: String) { self.name = name }
    var body: some View {
        Image(name).renderingMode(.template).fixedSize().accessibilityHidden(true)
    }
}

struct Cover: View {
    @Environment(Library.self) private var store
    let volume: Volume
    var id: UUID? = nil

    private var image: NSImage? {
        if let session = store.privateSession {
            let bytes = id.flatMap { session.cover($0) } ?? session.cover(volume.id)
            return bytes.flatMap(NSImage.init(data:))
        }
        return id.flatMap { NSImage(contentsOf: store.cover($0)) } ?? NSImage(contentsOf: store.cover(volume.id))
    }

    var body: some View {
        let _ = store.cloudCoverRevision
        Color.secondary.opacity(0.08).overlay {
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
            } else { Image(systemName: "book.closed") }
        }.clipShape(RoundedRectangle(cornerRadius: 4))
    }
}

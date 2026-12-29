import SwiftUI

struct ReaderView: View {
    private static let controlsWidth: CGFloat = 510
    private static let controlsHeight: CGFloat = 48

    @Environment(Library.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @Environment(\.typeScale) private var typeScale
    @AppStorage("pageAnimation") private var pageAnimation = PageAnimation.curl
    @AppStorage("paperColor") private var background = PaperColor.ink
    @AppStorage("readerCoverBlur") private var coverBlur = CoverBlurTone.off
    @AppStorage("pageFit") private var fit = PaperFit.fit
    @AppStorage("readerScrollAlignment") private var scrollAlignment = ReaderScrollAlignment.center
    @AppStorage("readerScrollWidth") private var scrollWidth = ReaderScrollColumn.defaultWidth
    @AppStorage("readerBrightness") private var brightness = 1.0
    @AppStorage("readerShowPageNumbers") private var showPageNumbers = false
    private var pageNumbers = ReaderPageNumberPreferences()
    @AppStorage("interfaceScale") private var controlScale = ReaderScale.standard
    @AppStorage("readerAutoTurnSeconds") private var storedAutoTurnSeconds = 10
    @State private var autoTurnEnabled = false
    @State private var scrollPhase: ScrollPhase = .idle
    var style = PaperStyle()
    private var monochrome = MangaMonochrome()
    private var gestures = ReaderGestures()
    @State private var readerPanel: ReaderPanel?
    @State private var controlsOpeningTap: ReaderTap?
    @State private var isFullScreen = false
    @State private var isLandscape = false
    @State private var pageAI = ReaderAIState()
    private let bookPreload = BookAIPreload.shared
    @State private var preloadedAI = [AIPageLocation: CGImage]()
    @State private var loadedPreload: PreloadedReadKey?
    @State private var aiImages = [AIPageLocation: CGImage]()
    @State private var pendingAI: AIConfirmation?
    let book: Book
    let volume: Volume

    @State private var failedVolume: Volume?
    @State private var crossing = false
    @State private var automaticDestination: UUID?
    @State private var crossingTask: Task<Void, Never>?
    @State private var finished = false
    @State private var imageVolume: UUID?
    @State private var images = [Int: CGImage]()
    @State private var turnImages = [SheetKey: CGImage]()
    @State private var landscape: [UUID: IndexSet] = [:]
    @State private var problem: String?
    @State private var retry = 0
    @State private var loadedKey: String?
    @State private var prefetchedKey: String?
    @State private var panningDrag = false
    @State private var turn: Turn?
    @State private var anchor: CGPoint?
    @State private var pan = CGSize.zero
    @State private var panStart = CGSize.zero
    @State private var zoom: CGFloat = 1
    @State private var generation = 0
    @State private var queued = [Int]()
    @State private var pageSeek: PageSeek?
    @State private var jumpOrigin: Location?
    @State private var bookmarkNotice: Date?
    @State private var bookmarkAdded = true
    @State private var bookmarkPull = BookmarkPullState()
    @State private var pendingThought: Location?
    @State private var thoughtPage: Location?
    @State private var closingThought: (location: Location, animation: UUID)?
    @State private var thoughtDraft = ""
    @State private var thoughtSaveFailed = false
    @State private var thoughtPullBack: CGFloat = 0
    @GestureState private var scrollHold = false
    fileprivate struct Location: Hashable, Identifiable {
        let volume: UUID
        let page: Int
        var id: Self { self }
    }
    @State private var scrollPosition = ScrollPosition(idType: Location.self)
    @State private var scrollOffset = CGPoint.zero
    private var scrollTo: Location? { scrollPosition.viewID(type: Location.self) }
    @State private var visibleLocations = Set<Location>()
    @State private var scrollReady = false
    @State private var scrollZoom: CGFloat = 1
    @State private var scrollZoomStart: CGFloat = 1
    @State private var displayedScrollZoom: CGFloat = 1
    @State private var scrollFocus = CGPoint.zero

    private struct Turn {
        struct Release: Equatable {
            let commit: Bool
            var velocity: CGFloat = 0
        }

        struct Settlement: Equatable {
            let turn: ObjectIdentifier
            let release: Release
        }

        let destination: Int
        let side: CGFloat
        let corner: CGFloat
        let spread: Bool
        let gesture: ReaderTurnGesture?
        let progress = PageTurnProgress()
        var release: Release?

        var settlement: Settlement? {
            release.map { Settlement(turn: ObjectIdentifier(progress), release: $0) }
        }
    }

    private struct SheetKey: Hashable {
        let volume: UUID
        let pages: [Int]
        let images: [ObjectIdentifier]
        let size: CGSize
        let scale: CGFloat
        let fit: PaperFit
        let rightToLeft: Bool
        let background: PaperColor
        let blur: CoverBlurTone
        let numberScale: CGFloat?
        let numberAppearance: ReaderPageNumberAppearance?
        let monochrome: Double?
        let texture: PaperTexture?
        let grain: Double
        let warmth: Double
        let spine: Double
        let bend: Double
    }

    private var animating: Bool { turn?.release != nil }

    private struct PageSeek {
        enum Source { case slider, page, scrolling }
        let source: Source
        let volume: UUID
        let start: Int
        let origin: CGPoint
        var target: Int
        let initialBrightness: Double
        var axis: ReaderHoldDragAxis?
        var brightnessPreview: Double?

        var showsProgress: Bool { source == .slider || axis == .progress }
    }

    private enum AIConfirmation {
        case download(PageAIRequest, bytes: Int)
        case upload(PageAIRequest)
        case preload(BookAIPlan, services: [String], downloadBytes: Int)

        var title: String {
            switch self {
            case let .download(request, _): AppText.format("下载\(AppText.string(request.operation.title))模型？")
            case .upload: AppText.string("将当前漫画页发送给 AI 服务？")
            case .preload: AppText.string("开始全本预加载？")
            }
        }

        var actionTitle: String {
            switch self {
            case .download: AppText.string("下载并启用")
            case .upload: AppText.string("发送并处理")
            case .preload: AppText.string("开始预加载")
            }
        }
    }

    private var layoutMode: DisplayMode { book.mode.resolved(isLandscape: isLandscape) }

    private func group(at page: Int) -> [Int] {
        volume.pages(at: page, mode: layoutMode, landscape: landscape[volume.id] ?? [])
    }
    private var pages: [Int] { group(at: volume.page) }
    private var start: Int { pages[0] }
    private var canAnimate: Bool { !reduceMotion && pageAnimation != .none && zoom == 1 }
    private var menuVisible: Bool { store.controlsVisible || readerPanel != nil }
    private var pageInputEnabled: Bool {
        !menuVisible && pageSeek == nil && thoughtPage == nil && !scrollHold && !finished && problem == nil
    }
    private var holdCanSeekProgress: Bool { gestures.holdToSeek && volume.count > 1 }
    private var canBeginPageHold: Bool {
        store.active && store.panel == nil && !menuVisible && thoughtPage == nil && problem == nil &&
            !finished && !crossing && (gestures.holdToAdjustBrightness || holdCanSeekProgress)
    }
    private var showsHoldHint: Bool {
        guard canBeginPageHold else { return false }
        if let pageSeek { return pageSeek.source != .slider && pageSeek.axis == nil }
        return scrollHold
    }
    private var zoomMotion: Animation? { reduceMotion ? nil : .smooth(duration: 0.28) }
    private var paperBackground: some View { style.backdrop(background.color) }
    private var visibleImages: [Int: CGImage] { imageVolume == volume.id ? images : store.transitionPages }
    private var readerScheme: ColorScheme {
        let coverVisible = book.mode == .scrolling
            ? volume.page == 0 && visibleLocations.contains(Location(volume: volume.id, page: 0))
            : pages == [0] && visibleImages[0] != nil
        return (coverVisible ? coverBlur.scheme : nil) ?? background.scheme
    }
    private var aiDisplayLocked: Bool { turn != nil || crossing }
    private var aiReady: Bool {
        if book.mode == .scrolling { return visibleLocations.contains(Location(volume: volume.id, page: volume.page)) }
        return loadedKey == readKey && pages.allSatisfy { visibleImages[$0] != nil }
    }
    private struct PreloadedReadKey: Equatable {
        let book: UUID
        let locations: Set<AIPageLocation>
        let selection: Int
        let newlyCompleted: AIPageLocation?
    }

    private var preloadReadKey: PreloadedReadKey {
        let locations: Set<AIPageLocation> = if store.isPrivate {
            []
        } else if book.mode == .scrolling {
            Set(visibleLocations.map { AIPageLocation(volume: $0.volume, page: $0.page) })
        } else {
            Set(pages.map { AIPageLocation(volume: volume.id, page: $0) })
        }
        let recent = bookPreload.completedPage.flatMap { locations.contains($0) ? $0 : nil }
        return PreloadedReadKey(book: book.id, locations: locations,
                               selection: bookPreload.selectionRevision, newlyCompleted: recent)
    }

    private var automaticAIKey: String? {
        guard !store.isPrivate, aiReady, pageAI.hasLocalWork, !bookPreload.isRunning(for: book.id),
              loadedPreload == preloadReadKey,
              pages.contains(where: { preloadedAI[AIPageLocation(volume: volume.id, page: $0)] == nil }) else { return nil }
        return readKey + "-" + String(pageAI.retry)
    }

    private var nextAIPages: [Int] {
        guard book.mode != .scrolling, let last = pages.last, last + 1 < volume.count else { return [] }
        return group(at: last + 1)
    }
    private var next: Volume? {
        guard let i = book.volumes.firstIndex(where: { $0.id == volume.id }), i + 1 < book.volumes.count else { return nil }
        return book.volumes[i + 1]
    }
    private var previous: Volume? {
        guard let i = book.volumes.firstIndex(where: { $0.id == volume.id }), i > 0 else { return nil }
        return book.volumes[i - 1]
    }
    // Use the requested page, as discovering a landscape scan can change the spread start.
    private var readKey: String { "\(volume.id)-\(layoutMode.rawValue)-\(volume.separateCover)-\(volume.page)-\(retry)" }

    private var autoTurnInterval: Int {
        let range = ReaderOptions.autoTurnRange
        return min(range.upperBound, max(range.lowerBound, storedAutoTurnSeconds))
    }

    private var autoTurnKey: String? {
        guard autoTurnEnabled, store.active, store.reading == volume.id, store.panel == nil, !store.busy,
              readerPanel == nil, pendingAI == nil, pageSeek == nil, thoughtPage == nil, pendingThought == nil,
              bookmarkPull.session == nil, !scrollHold,
              !finished, problem == nil, aiReady, !aiDisplayLocked,
              anchor == nil, queued.isEmpty else { return nil }
        if book.mode == .scrolling {
            guard scrollReady, scrollPhase == .idle else { return nil }
        } else if let target = destination(1) {
            guard ready(target) || prefetchedKey == readKey else { return nil }
        }
        return "\(readKey)-\(autoTurnInterval)"
    }

    private var readerSurface: some View {
        GeometryReader { geo in
            ZStack {
                paperBackground.ignoresSafeArea()
                if book.mode == .scrolling {
                    continuous(geo.size)
                        .allowsHitTesting(readerPanel == nil && thoughtPage == nil)
                        .accessibilityHidden(readerPanel != nil || thoughtPage != nil)
                } else {
                    let sheets = turnSheetKeys(in: geo.size)
                    paginated(geo.size)
                        .allowsHitTesting(!menuVisible || thoughtPage != nil)
                        .accessibilityHidden(!pageInputEnabled && thoughtPage == nil)
                        .task(id: readKey) { await loadPages() }
                        .task(id: sheets) { await prepareTurnImages(sheets) }
                        .task(id: turn?.settlement) {
                            guard let turn, let release = turn.release else { return }
                            await animateRelease(turn, release: release)
                        }
                        .task(id: pageAnimation) {
                            if pageAnimation == .curl && !reduceMotion {
                                await PaperFold.prepare(size: geo.size, paper: style)
                            }
                        }
                        .onDisappear { turnImages.removeAll() }
                }
                Color.black.opacity(1 - ReaderBrightness.clamped(pageSeek?.brightnessPreview ?? brightness))
                    .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
                GlassPresentationLayer(isPresented: showsHoldHint || pageSeek?.brightnessPreview != nil) {
                    if let preview = pageSeek?.brightnessPreview {
                        Label(preview.formatted(.percent.precision(.fractionLength(0))),
                              systemImage: preview > 0.5 ? "sun.max.fill" : "sun.min.fill")
                            .miFont(15, .semibold).monospacedDigit()
                            .padding(.horizontal, 18).padding(.vertical, 10)
                            .boomGlassEffect(in: Capsule())
                            .allowsHitTesting(false)
                            .accessibilityLabel("阅读亮度")
                            .accessibilityValue(preview.formatted(.percent.precision(.fractionLength(0))))
                    } else if showsHoldHint {
                        VStack(alignment: .leading, spacing: 8) {
                            if gestures.holdToAdjustBrightness {
                                Label("上下拖动调节亮度", systemImage: "sun.max")
                            }
                            if holdCanSeekProgress {
                                Label("左右拖动调整进度", systemImage: "arrow.left.and.right")
                            }
                        }
                        .miFont(13, .medium)
                        .padding(.horizontal, 18).padding(.vertical, 10)
                        .boomGlassEffect(in: RoundedRectangle(cornerRadius: 16))
                    }
                }
                .allowsHitTesting(false)
                readerChrome(geo.size)
                    .allowsHitTesting(menuVisible && thoughtPage == nil)
                    .accessibilityHidden(thoughtPage != nil)
                GlassPresentationLayer(isPresented: jumpOrigin?.volume == volume.id && pageSeek == nil &&
                                       readerPanel == nil && thoughtPage == nil && !finished && problem == nil, anchor: .bottom) {
                    if let jumpOrigin { undoJumpButton(jumpOrigin) }
                }
                .padding(.bottom, 20 + (menuVisible ? 60 * controlScale : 0))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                GlassPresentationLayer(isPresented: store.transitionLabel != nil && readerPanel == nil, anchor: .top, offset: -8) {
                    if let label = store.transitionLabel {
                        Text(label).miFont(13, .medium)
                            .padding(.horizontal, 14).padding(.vertical, 7)
                            .boomGlassEffect(in: Capsule())
                    }
                }
                .padding(.top, store.controlsVisible ? 34 + 50 * controlScale : 38)
                .frame(maxHeight: .infinity, alignment: .top)
                .allowsHitTesting(false)
                .task(id: store.transitionLabel) {
                    guard let label = store.transitionLabel else { return }
                    try? await Task.sleep(for: .seconds(1.2))
                    guard !Task.isCancelled, store.transitionLabel == label else { return }
                    store.transitionLabel = nil
                }
                GlassPresentationLayer(isPresented: bookmarkNotice != nil, anchor: .top, offset: -8) {
                    Label(bookmarkAdded ? "已添加书签" : "已移除书签",
                          systemImage: bookmarkAdded ? "bookmark.fill" : "bookmark")
                        .miFont(13, .medium)
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .boomGlassEffect(in: Capsule())
                }
                .padding(.top, 38)
                .frame(maxHeight: .infinity, alignment: .top)
                .allowsHitTesting(false)
                .task(id: bookmarkNotice) {
                    guard let bookmarkNotice else { return }
                    try? await Task.sleep(for: .seconds(1.4))
                    guard !Task.isCancelled, self.bookmarkNotice == bookmarkNotice else { return }
                    self.bookmarkNotice = nil
                }
                if book.mode == .scrolling {
                    GlassPresentationLayer(isPresented: thoughtPage != nil, anchor: .bottom) {
                        if let location = thoughtPage ?? closingThought?.location {
                            scrollThoughtEditor(at: location, in: geo.size)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 20)
                }
                GlassPresentationLayer(isPresented: finished) { endCard }
                GlassPresentationLayer(isPresented: problem != nil) {
                    if let problem {
                        VStack(spacing: 14) {
                            Text(problem).frame(maxWidth: 350)
                            HStack {
                                Button("返回书库") { closeReader(nil) }
                                if !store.isPrivate { Button("重新定位") {
                                    closeReader {
                                        store.panel = .book(book.id)
                                        store.relink(failedVolume ?? volume)
                                    }
                                } }
                                Button("重试") {
                                    self.problem = nil
                                    if let target = failedVolume { cross(target, forward: target.id == next?.id) }
                                    else { retry += 1 }
                                }.buttonStyle(.glassCapsuleProminent)
                            }.buttonStyle(.glassCapsule)
                        }.padding(20).boomGlassEffect(in: RoundedRectangle(cornerRadius: 20))
                    }
                }
            }
            .clipped()
            .background {
                ReaderPinchInput(canClose: {
                    gestures.pinchToClose && store.active && store.reading == volume.id &&
                        store.panel == nil && !store.busy && readerPanel == nil &&
                        pageSeek == nil && thoughtPage == nil && pendingAI == nil && !scrollHold
                }, atMinimumZoom: { magnification <= 1 }, progress: pinchCloseProgress,
                                 close: { closeReader(nil) })
            }
            .onChange(of: geo.size, initial: true) {
                isLandscape = geo.size.width > geo.size.height
                cancelTurn()
                resetZoom()
            }
        }
    }

    var pinchCloseProgress: (CGFloat) -> Void = { _ in }
    let closeReader: ((() -> Void)?) -> Void

    private var configuredReader: some View {
        readerSurface
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(background.color)
        .preferredColorScheme(readerScheme)
        .onChange(of: style.enabled) { cancelTurn() }
        .onChange(of: fit) {
            cancelTurn()
            withAnimation(zoomMotion) { resetZoom() }
        }
        .onChange(of: store.active) { if !store.active { cancelTurn() } }
        .task(id: autoTurnKey) {
            guard let key = autoTurnKey else { return }
            try? await Task.sleep(for: .seconds(autoTurnInterval))
            guard !Task.isCancelled, autoTurnKey == key else { return }
            step(1)
        }
        .onChange(of: gestures.holdToSeek) { if pageSeek?.source != .slider { finishSeek(commit: false) } }
        .onChange(of: gestures.holdToAdjustBrightness) { if pageSeek?.source != .slider { finishSeek(commit: false) } }
        .onChange(of: pageAnimation) { cancelTurn() }
        .onChange(of: reduceMotion) { cancelTurn() }
        .onChange(of: book.mode) {
            cancelTurn()
            resetZoom()
            finished = false
            problem = nil
            scrollZoom = 1
            scrollZoomStart = 1
            displayedScrollZoom = 1
            if book.mode != .scrolling { scrollReady = false; visibleLocations.removeAll() }
        }
    }

    private var observedReader: some View {
        configuredReader
        .onChange(of: store.controlsVisible) { if !store.controlsVisible { readerPanel = nil } }
        .onChange(of: store.panel?.id) {
            if store.panel != nil {
                readerPanel = nil
                pendingThought = nil
            }
        }
        .onChange(of: readyThought) { _, location in
            if let location { openThought(at: location) }
        }
        .onChange(of: problem) { if problem != nil { pendingThought = nil } }
        .onAppear { isFullScreen = NSApp.mainWindow?.styleMask.contains(.fullScreen) ?? false }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { _ in isFullScreen = true }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in isFullScreen = false }
        .onChange(of: book.readingDirection) { cancelTurn(); resetZoom() }
        .onChange(of: volume.id) {
            pendingThought = nil
            jumpOrigin = nil
            resetZoom()
            finished = false
            failedVolume = nil
            problem = nil
            // A manual selection starts a fresh interaction. An automatic crossing
            // keeps the input view, including any gesture or queued turns, alive.
            if automaticDestination != volume.id {
                cancelTurn()
                if book.mode == .scrolling { scrollPosition.scrollTo(id: Location(volume: volume.id, page: volume.page), anchor: .top) }
            }
            automaticDestination = nil
            if book.mode == .scrolling {
                store.transitionPages = [:]
                updatePosition()
            }
        }
        .onDisappear { cancelTurn(); pageAI.cancel() }
    }

    var body: some View {
        observedReader
        .onChange(of: readKey) {
            pendingAI = nil
            controlsOpeningTap = nil
            pageAI.pageChanged(volume: volume.id, keep: Set(pages + nextAIPages))
        }
        .onChange(of: pageAI.revision) { syncAIImages() }
        .onChange(of: aiDisplayLocked) { syncAIImages() }
        .task(id: preloadReadKey) { await loadPreloadedAI(preloadReadKey) }
        .task(id: automaticAIKey) {
            guard automaticAIKey != nil else { pageAI.automaticWork = nil; return }
            let missing = pages.filter { preloadedAI[AIPageLocation(volume: volume.id, page: $0)] == nil }
            let nearby = nextAIPages.filter { preloadedAI[AIPageLocation(volume: volume.id, page: $0)] == nil }
            await pageAI.processLocally(volume: volume, pages: missing, nearby: nearby)
        }
        .alert(pendingAI?.title ?? "", isPresented: aiConfirmationPresented, presenting: pendingAI) { confirmation in
            Button(confirmation.actionTitle) { confirmAI(confirmation) }
            Button("取消", role: .cancel) { pendingAI = nil }
        } message: { confirmation in
            switch confirmation {
            case let .download(_, bytes):
                let size = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
                Text("首次使用需要下载约 \(size) 的本机模型，下载后可离线使用。")
            case let .upload(request):
                let service = request.provider == .replicate ? request.provider.title : (try? request.endpoint().host) ?? request.provider.title
                Text("所选服务（\(service)）会收到当前 \(pages.count) 页，服务商可能按请求收费。")
            case let .preload(_, services, bytes):
                Text(preloadConfirmationText(services: services, bytes: bytes))
            }
        }
        .onExitCommand {
            if thoughtPage != nil { closeThought() }
            else if pageSeek != nil { finishSeek(commit: false) }
            else if readerPanel != nil { dismissPanel() }
            else if store.controlsVisible { toggleControls() }
            else { closeReader(nil) }
        }
    }

    private func preparePages(in item: Volume, at page: Int) async throws -> [Int] {
        try await store.prepareCloudFile(item)
        guard layoutMode == .spread else { return [page] }
        // At most four indices cover the current spread and the next one.
        let wide = try await store.pageCache.landscapePages(item, through: page + 3)
        try Task.checkCancellation()
        if landscape[item.id] != wide { landscape[item.id] = wide }
        return item.pages(at: page, mode: .spread, landscape: wide)
    }

    private func loadPages() async {
        guard !Task.isCancelled, store.reading == volume.id else { return }
        let current: [Int]
        do {
            current = try await preparePages(in: volume, at: volume.page)
        } catch {
            if !Task.isCancelled {
                queued.removeAll()
                problem = error.localizedDescription
            }
            return
        }
        guard !Task.isCancelled, store.reading == volume.id else { return }
        let index = current[0]
        let neighbors = [current.last! + 1, index - 1].filter { (0..<volume.count).contains($0) }
        let nearby = neighbors.flatMap { group(at: $0) }
        let wanted = Set(current + nearby)
        if imageVolume != volume.id {
            images = store.transitionPages
            imageVolume = volume.id
            store.transitionPages = [:]
        }
        images = images.filter { wanted.contains($0.key) }
        for page in current where images[page] == nil {
            do {
                let image = try await store.pageCache.image(volume, page: page)
                try Task.checkCancellation()
                images[page] = image
            } catch {
                if Task.isCancelled { return }
                queued.removeAll()
                problem = error.localizedDescription
                return
            }
        }
        guard !Task.isCancelled else { return }
        loadedKey = readKey
        store.didDisplay()
        dequeue()
        for page in nearby where images[page] == nil {
            let image = try? await store.pageCache.image(volume, page: page)
            guard !Task.isCancelled else { return }
            if let image { images[page] = image }
            if queued.first.flatMap(destination).map(ready) == true { dequeue() }
        }
        prefetchedKey = readKey
        dequeue()
        if let next, volume.count - index <= 4 { await prefetch(next, at: 0) }
        if let previous, index < 2 { await prefetch(previous, at: previous.count - 1) }
    }

    private func prefetch(_ target: Volume, at page: Int) async {
        guard !crossing, target.cloud == nil || FileManager.default.fileExists(atPath: target.url.path),
              let indices = try? await preparePages(in: target, at: page) else { return }
        for index in indices {
            if Task.isCancelled || crossing { return }
            _ = try? await store.pageCache.image(target, page: index)
        }
    }


    // The reading area is the sheet. Only the artwork inside it pans or zooms.
    private func visibleSheet(_ indices: [Int], imageSize: CGSize, window: CGSize,
                              translation: CGSize = .zero, scale: CGFloat = 1, interactive: Bool = false,
                              numberAppearance: ReaderPageNumberAppearance?) -> some View {
        let origin = ReaderZoom(viewport: window, image: imageSize, rightToLeft: book.rightToLeft).origin
        return sheet(indices, size: imageSize, editorHeight: window.height * 0.5, interactive: interactive)
            .scaleEffect(scale)
            .offset(x: translation.width + origin.width, y: translation.height + origin.height)
            .frame(width: window.width, height: window.height)
            .background {
                if coverBlur != .off, indices == [0], let artwork = visibleImages[0] {
                    ReaderCoverBackdrop(artwork: artwork, tone: coverBlur, paper: style)
                } else {
                    paperBackground
                }
            }
            .overlay(alignment: .bottom) {
                if let numberAppearance { sheetPageNumbers(indices, appearance: numberAppearance) }
            }
            .clipped()
    }

    private var sheetNumberAppearance: ReaderPageNumberAppearance? {
        showPageNumbers && pageNumbers.style != .glassCapsule ? pageNumbers.appearance : nil
    }

    private func sheetPageNumbers(_ indices: [Int], appearance: ReaderPageNumberAppearance) -> some View {
        let ordered = book.rightToLeft ? Array(indices.reversed()) : indices
        return HStack {
            if ordered.count == 2 { ReaderPageNumber(index: ordered[0], appearance: appearance) }
            Spacer(minLength: 0)
            if let last = ordered.last { ReaderPageNumber(index: last, appearance: appearance) }
        }
        .allowsHitTesting(false)
    }

    private func sheetKey(_ indices: [Int], in size: CGSize) -> SheetKey {
        let sources = indices.compactMap { index in
            aiImages[AIPageLocation(volume: volume.id, page: index)] ?? visibleImages[index]
        }
        let numberAppearance = sheetNumberAppearance
        return SheetKey(volume: volume.id, pages: indices, images: sources.map(ObjectIdentifier.init),
                        size: size, scale: displayScale, fit: fit, rightToLeft: book.rightToLeft,
                        background: background, blur: coverBlur, numberScale: numberAppearance == nil ? nil : typeScale,
                        numberAppearance: numberAppearance,
                        monochrome: monochrome.adjustment, texture: style.enabled ? style.texture : nil,
                        grain: style.grain, warmth: style.warmth, spine: style.spine, bend: style.bend)
    }

    private func turnSheetKeys(in size: CGSize) -> [SheetKey] {
        guard canAnimate, turn == nil, readerPanel == nil, loadedKey == readKey,
              size.width > 0, size.height > 0 else { return [] }
        let neighbors = [destination(1), destination(-1)].compactMap { $0 }.filter(ready)
        return ([start] + neighbors).map { sheetKey(group(at: $0), in: size) }
    }

    // Render the fixed artwork, paper grain and binding once between gestures.
    // The previous destination can be reused verbatim as the new current page.
    private func prepareTurnImages(_ sheets: [SheetKey]) async {
        guard turn == nil, !Task.isCancelled, !sheets.isEmpty || !canAnimate else { return }
        turnImages = turnImages.filter { sheets.contains($0.key) }
        for key in sheets where turnImages[key] == nil {
            await Task.yield()
            guard !Task.isCancelled, turn == nil, !crossing else { return }
            let artwork = visibleSheet(key.pages, imageSize: bounds(for: key.size, indices: key.pages), window: key.size,
                                       numberAppearance: key.numberAppearance)
                .environment(\.typeScale, key.numberScale ?? typeScale)
                .environment(\.displayScale, key.scale)
            let renderer = ImageRenderer(content: artwork)
            renderer.isOpaque = true
            // Limit the three temporary sheets on large external displays.
            renderer.scale = min(key.scale, sqrt(8_000_000 / (key.size.width * key.size.height)))
            turnImages[key] = renderer.cgImage
        }
    }

    @ViewBuilder private func turnSheet(_ indices: [Int], in size: CGSize, translation: CGSize = .zero) -> some View {
        if translation == .zero, let image = turnImages[sheetKey(indices, in: size)] {
            Image(decorative: image, scale: 1).resizable().frame(width: size.width, height: size.height)
        } else {
            visibleSheet(indices, imageSize: bounds(for: size, indices: indices), window: size, translation: translation,
                         numberAppearance: sheetNumberAppearance)
        }
    }

    private func paginated(_ size: CGSize) -> some View {
        let frame = bounds(for: size)
        return ZStack {
            if pages.allSatisfy({ visibleImages[$0] != nil }) {
                if let turn, ready(turn.destination) {
                    let target = group(at: turn.destination)
                    let reverse = turn.spread && pageAnimation == .curl ? turnImages[sheetKey(target, in: size)] : nil
                    PageTurn(style: pageAnimation, size: size, progress: turn.progress, side: turn.side,
                             corner: turn.corner, spread: turn.spread, vertical: verticalTurning, page: start,
                             reverseImage: reverse) {
                        turnSheet(pages, in: size, translation: pan)
                    } target: {
                        turnSheet(target, in: size)
                    }
                    .id(ObjectIdentifier(turn.progress))
                } else {
                    visibleSheet(pages, imageSize: frame, window: size, translation: pan,
                                 scale: zoom, interactive: turn == nil, numberAppearance: sheetNumberAppearance)
                        .animation(zoomMotion, value: fit)
                }
                // Glass needs to sample the live page outside the cached sheets and curl shader.
                if showPageNumbers && pageNumbers.style == .glassCapsule {
                    sheetPageNumbers(pages, appearance: pageNumbers.appearance)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
            } else { ProgressView() }
            PageInput(
                canInteract: { store.active && pageInputEnabled },
                down: { point in
                    guard !finished, problem == nil else { return }
                    finishSettlingTurn()
                    panningDrag = false
                    anchor = point
                    panStart = pan
                    store.input()
                },
                drag: { drag($0, view: size, frame: frame) },
                up: { release($0, speed: $1, view: size, frame: frame) },
                cancel: cancelTurn,
                magnify: { factor, point in
                    setZoom(zoom * factor, in: size, around: point, interactive: true)
                },
                panOrTurn: { delta, crossed in
                    if zoom > 1 || (crossed ? along(frame) > along(size) + 1 : frame.height > size.height || frame.width > size.width) {
                        shift(pan, by: delta, size: size)
                    } else if crossed { step(along(delta) < 0 ? direction : -direction) }
                },
                key: { key in handleKey(key, size: size) },
                doubleTapEnabled: gestures.doubleTapZoom,
                holdToSeekEnabled: gestures.holdDragEnabled,
                doubleTap: { toggleDoubleTapZoom(at: $0, in: size) },
                beginSeeking: { beginSeek(.page, origin: $0) },
                seek: { updateSeek(at: $0, size: size) },
                endSeeking: {
                    updateSeek(at: $0, size: size)
                    if pageSeek?.source == .page { finishSeek(commit: true) }
                },
                verticalTurning: verticalTurning,
                generation: generation,
                swipe: { swipe($0, span: along(size), canPanAlongAxis: along(frame) > along(size) + 1) },
                pullBookmark: { gesture, origin in handleBookmarkPull(gesture, at: origin, view: size, frame: frame) },
                releasesTapImmediately: { isControlsTap($0, in: size) }
            )
            .allowsHitTesting(thoughtPage == nil)
            .accessibilityHidden(thoughtPage != nil)
            .accessibilityElement().accessibilityLabel("\(book.info.title)，第 \(start + 1) 页，共 \(volume.count) 页")
            .accessibilityAction(named: "下一页") { step(1) }
            .accessibilityAction(named: "上一页") { step(-1) }
            .accessibilityAction(named: "写想法") { openThought(at: Location(volume: volume.id, page: start)) }
        }.frame(width: size.width, height: size.height).clipped()
    }

    private func bounds(for size: CGSize, indices input: [Int]? = nil) -> CGSize {
        let indices = input ?? pages
        let ratios = indices.compactMap { visibleImages[$0] }.map { CGFloat($0.width) / CGFloat($0.height) }
        let ratio = ratios.isEmpty ? 0.7 : ratios.reduce(0, +)
        let height: CGFloat
        switch fit {
        case .fill: height = max(size.height, size.width / ratio)
        case .width: height = size.width / ratio
        case .fit: height = min(size.height, size.width / ratio)
        }
        return CGSize(width: height * ratio, height: height)
    }

    private func sheetPages(_ indices: [Int], height: CGFloat) -> [(index: Int, width: CGFloat)] {
        let ordered = book.rightToLeft ? Array(indices.reversed()) : indices
        return ordered.compactMap { index in
            guard let image = visibleImages[index] else { return nil }
            return (index, height * CGFloat(image.width) / CGFloat(image.height))
        }
    }

    private func sheet(_ indices: [Int], size: CGSize, editorHeight: CGFloat, interactive: Bool) -> some View {
        let leaves = sheetPages(indices, height: size.height)
        return HStack(spacing: 0) {
            ForEach(leaves, id: \.index) { leaf in
                if let original = visibleImages[leaf.index] {
                    let location = Location(volume: volume.id, page: leaf.index)
                    let image = aiImages[AIPageLocation(volume: volume.id, page: leaf.index)] ?? original
                    let side = leaves.count == 2 ? (leaf.index == leaves.first?.index ? -1 : 1) : 0
                    style.surface(Image(decorative: image, scale: 1), page: leaf.index, side: side,
                                  monochromeStrength: monochrome.adjustment)
                        .frame(width: leaf.width, height: size.height)
                        .modifier(PagePullMotion(pull: bookmarkPull, location: location, enabled: interactive))
                        .modifier(thoughtMotion(at: location, height: min(size.height * 0.62, editorHeight), enabled: interactive))
                }
            }
        }.frame(width: size.width, height: size.height).clipped()
    }

    private var verticalTurning: Bool { book.readingDirection.isVertical }
    private var direction: Int { book.readingDirection.forward }

    private func along(_ size: CGSize) -> CGFloat { verticalTurning ? size.height : size.width }
    private func across(_ size: CGSize) -> CGFloat { verticalTurning ? size.width : size.height }

    private func destination(_ delta: Int) -> Int? {
        let page = delta > 0 ? pages.last! + 1 : start - 1
        guard (0..<volume.count).contains(page) else { return nil }
        return group(at: page)[0]
    }

    private func ready(_ target: Int) -> Bool {
        group(at: target).allSatisfy { images[$0] != nil }
    }

    private func turnsSpread(to target: Int) -> Bool {
        !verticalTurning && layoutMode == .spread && pages.count == 2 && group(at: target).count == 2
    }

    private func beginTurn(side: CGFloat, corner: CGFloat, span: CGFloat, fromTrackpad: Bool = false) -> Bool {
        guard canAnimate, !crossing, turn == nil, loadedKey == readKey,
              let target = destination(Int(side) * direction) else { return false }
        let spread = turnsSpread(to: target)
        let gesture = ReaderTurnGesture(span: span, fromTrackpad: fromTrackpad,
                                        singleCurl: pageAnimation == .curl && !spread)
        // Retain the live finger position while the neighbor is decoding.
        // The first frame can then appear even if the finger has stopped.
        turn = Turn(destination: target, side: side, corner: corner, spread: spread, gesture: gesture)
        return true
    }

    private func drag(_ point: CGPoint, view: CGSize, frame: CGSize) {
        guard let anchor, !animating, !crossing else { return }
        let delta = CGSize(width: point.x - anchor.x, height: point.y - anchor.y)
        if let turn {
            updateTurn(turn, distance: -along(delta) * turn.side, across: across(delta))
            return
        }
        guard loadedKey == readKey else { return }
        if !panningDrag, bookmarkPull.session != nil || ReaderBookmarkGesture.starts(delta),
           handleBookmarkPull(.changed(distance: delta.height), at: anchor, view: view, frame: frame) {
            return
        }
        let movement = along(delta)
        let crossMovement = across(delta)
        let span = along(view)
        let origin = along(CGSize(width: anchor.x, height: anchor.y)) - span / 2
        let edge = abs(origin) >= span * 0.32
        if abs(crossMovement) > 6 && abs(crossMovement) > abs(movement) && across(frame) > across(view) {
            panningDrag = true
        }
        if zoom > 1 || panningDrag || (!edge && along(frame) > span + 1) {
            shift(panStart, by: delta, size: view)
            return
        }
        let side: CGFloat = edge ? (origin > 0 ? 1 : -1) : (movement < 0 ? 1 : -1)
        let distance = -movement * side
        guard ReaderTurnGesture.starts(along: distance, across: crossMovement) else { return }
        let crossOrigin = across(CGSize(width: anchor.x, height: anchor.y))
        let corner = max(-1, min(1, crossOrigin * 2 / max(1, across(view)) - 1))
        guard beginTurn(side: side, corner: corner, span: span), let turn else { return }
        updateTurn(turn, distance: distance, across: crossMovement)
    }

    private func release(_ point: CGPoint, speed: CGFloat, view: CGSize, frame: CGSize) {
        guard let anchor else { return }
        self.anchor = nil
        let delta = CGSize(width: point.x - anchor.x, height: point.y - anchor.y)
        let movement = along(delta)
        let span = along(view)
        let origin = along(CGSize(width: anchor.x, height: anchor.y)) - span / 2
        if panningDrag { return }
        if bookmarkPull.session != nil || ReaderBookmarkGesture.starts(delta),
           handleBookmarkPull(.ended(distance: delta.height), at: anchor, view: view, frame: frame) {
            return
        }
        if let turn, !animating, turn.gesture?.fromTrackpad == false {
            releaseTurn(turn, distance: -movement * turn.side, across: across(delta),
                        speed: -speed * turn.side, span: span)
        } else if zoom == 1, along(frame) <= span + 1 || abs(origin) >= span * 0.32,
                  ReaderTurnGesture.starts(along: abs(movement), across: across(delta)),
                  ReaderTurnGesture.commits(distance: abs(movement), speed: movement < 0 ? -speed : speed, dragSpan: span) {
            step(movement < 0 ? direction : -direction)
        } else if hypot(delta.width, delta.height) < ReaderTurnGesture.activationDistance {
            if isControlsTap(anchor, in: view) { openControls(at: point) }
            else { step((origin < 0 ? -1 : 1) * direction) }
        }
    }

    private func swipe(_ gesture: PageInput.Swipe, span: CGFloat, canPanAlongAxis: Bool) -> Bool {
        switch gesture {
        case let .changed(distance, cross):
            guard !canPanAlongAxis, zoom == 1 else { return false }
            finishSettlingTurn()
            if turn == nil {
                guard beginTurn(side: distance < 0 ? 1 : -1, corner: 0, span: span, fromTrackpad: true) else { return false }
                store.input()
            }
            guard let turn, turn.gesture?.fromTrackpad == true else { return false }
            updateTurn(turn, distance: -distance * turn.side, across: cross)
            return true
        case let .ended(distance, cross, speed):
            if let turn, turn.gesture?.fromTrackpad == true, !animating {
                releaseTurn(turn, distance: -distance * turn.side, across: cross, speed: -speed * turn.side, span: span)
            } else {
                guard zoom == 1, !canPanAlongAxis,
                      ReaderTurnGesture.commits(distance: abs(distance), speed: distance < 0 ? -speed : speed) else { return false }
                step(distance < 0 ? direction : -direction)
            }
            return true
        case .cancelled:
            guard turn?.gesture?.fromTrackpad == true, !animating else { return false }
            settle(commit: false)
            return true
        }
    }

    private func updateTurn(_ turn: Turn, distance: CGFloat, across: CGFloat) {
        guard let gesture = turn.gesture else { return }
        turn.progress.track(fraction: gesture.fraction(distance),
                            crossTravel: pageAnimation == .curl ? across * gesture.crossScale : nil)
    }

    private func releaseTurn(_ turn: Turn, distance: CGFloat, across: CGFloat, speed: CGFloat, span: CGFloat) {
        guard let gesture = turn.gesture else { return }
        updateTurn(turn, distance: distance, across: across)
        let commit = ReaderTurnGesture.commits(distance: distance, speed: speed,
                                               dragSpan: gesture.fromTrackpad ? nil : span)
        settle(commit: commit, velocity: speed / gesture.travel)
    }

    private func step(_ delta: Int) {
        guard problem == nil, !finished, pageSeek == nil else { return }
        pendingThought = nil
        store.input()
        if crossing || turn != nil || store.reading != volume.id || (book.mode != .scrolling && loadedKey != readKey) {
            queued.append(delta)
            return
        }
        guard let target = destination(delta) else {
            if delta > 0 { complete() }
            else if let previous { cross(previous, forward: false) }
            return
        }
        if book.mode == .scrolling { jump(target); return }
        guard ready(target) else {
            if prefetchedKey != readKey {
                queued.append(delta)
                return
            }
            problem = "无法读取相邻页，请检查文件后重试。"
            queued.removeAll()
            return
        }
        if canAnimate && queued.count < 3 {
            turn = Turn(destination: target, side: CGFloat(delta * direction), corner: 0.85,
                        spread: turnsSpread(to: target), gesture: nil, release: .init(commit: true))
        } else { jump(target) }
    }

    private func settle(commit: Bool, velocity: CGFloat = 0) {
        guard let turn else { return }
        guard ready(turn.destination) else {
            self.turn = nil
            if commit { step(Int(turn.side) * direction) } else { dequeue() }
            return
        }
        self.turn?.release = .init(commit: commit, velocity: velocity)
    }

    private func animateRelease(_ turn: Turn, release: Turn.Release) async {
        // Give the animation's starting pose a chance to render after a quick tap or flick.
        await Task.yield()
        guard !Task.isCancelled, self.turn?.settlement == turn.settlement else { return }
        let commit = release.commit
        guard ready(turn.destination) else {
            self.turn = nil
            if commit { step(Int(turn.side) * direction) } else { dequeue() }
            return
        }
        let end: CGFloat = commit ? 1 : 0
        let position = turn.progress.position
        let remaining = abs(end - position.fraction)
        guard remaining > 0.001 else { finishTurn(turn, commit: commit); return }
        let fullDuration: CGFloat = pageAnimation == .curl ? 0.255 : 0.19
        let towardEnd = max(0, commit ? release.velocity : -release.velocity)
        let duration = min(queued.isEmpty ? fullDuration : 0.105,
                           max(0.065, fullDuration * sqrt(remaining) / (1 + towardEnd * 0.14)))
        let startSlope = min(0.65, 0.2 * towardEnd * duration / max(0.01, remaining))
        withAnimation(.timingCurve(0.2, startSlope, 0.32, 1, duration: duration), completionCriteria: .removed) {
            turn.progress.position = .init(fraction: end, crossTravel: position.crossTravel == nil ? nil : 0)
        } completion: {
            finishTurn(turn, commit: commit)
        }
        // An interrupted or removed animation must not leave the input queue blocked.
        do {
            try await Task.sleep(for: .seconds(duration + 0.15))
            finishTurn(turn, commit: commit)
        } catch { return }
    }

    private func finishSettlingTurn() {
        guard let turn, let release = turn.release else { return }
        finishTurn(turn, commit: release.commit)
    }

    private func finishTurn(_ turn: Turn, commit: Bool) {
        // Another gesture can take over before the animation completion runs.
        guard self.turn?.settlement == turn.settlement else { return }
        self.turn = nil
        if commit { jump(turn.destination) } else { dequeue() }
    }

    private func dequeue() {
        guard !queued.isEmpty, turn == nil, !crossing, store.reading == volume.id else { return }
        // Ignore back presses at the very first page without stranding later turns.
        if start == 0 && previous == nil {
            queued.removeFirst(queued.prefix(while: { $0 < 0 }).count)
        }
        guard let delta = queued.first else { return }
        if book.mode != .scrolling {
            guard loadedKey == readKey else { return }
            if let target = destination(delta), !ready(target), prefetchedKey != readKey { return }
        }
        step(queued.removeFirst())
    }

    private func cancelTurn() {
        bookmarkPull.session = nil
        pendingThought = nil
        crossingTask?.cancel()
        crossing = false
        generation += 1
        turn = nil
        anchor = nil
        queued.removeAll()
        pageSeek = nil
    }

    @discardableResult
    private func beginSeek(_ source: PageSeek.Source, origin: CGPoint = .zero) -> Bool {
        guard pageSeek == nil, store.active, readerPanel == nil, problem == nil, !finished, !crossing,
              source == .slider ? volume.count > 1 : canBeginPageHold else { return false }
        cancelTurn()
        pageSeek = PageSeek(source: source, volume: volume.id, start: start, origin: origin, target: start,
                            initialBrightness: ReaderBrightness.clamped(brightness))
        store.input()
        return true
    }

    private func updateSeek(at point: CGPoint, size: CGSize) {
        guard var seek = pageSeek, seek.source != .slider, seek.volume == volume.id else { return }
        let dy = point.y - seek.origin.y
        if seek.axis == nil {
            switch ReaderHoldDragAxis.resolve(x: point.x - seek.origin.x, y: dy) {
            case .progress where holdCanSeekProgress: seek.axis = .progress
            case .brightness where gestures.holdToAdjustBrightness: seek.axis = .brightness
            default: return
            }
        }
        switch seek.axis {
        case .progress:
            seek.target = ReaderProgressPosition.draggedPage(at: point.x, from: seek.origin.x, start: seek.start,
                                                            width: size.width, count: volume.count, rightToLeft: book.rightToLeft)
        case .brightness:
            seek.brightnessPreview = ReaderBrightness.adjusted(from: seek.initialBrightness, movement: dy, height: size.height)
        case nil: return
        }
        pageSeek = seek
        store.input()
    }

    private func finishSeek(commit: Bool) {
        guard let seek = pageSeek else { return }
        pageSeek = nil
        guard commit, seek.volume == volume.id else { return }
        if let preview = seek.brightnessPreview {
            brightness = preview
        } else if seek.showsProgress {
            jumpWithUndo(seek.target)
        }
    }

    private func selectProgress(_ page: Int) {
        if pageSeek?.source == .slider {
            pageSeek?.target = page
            store.input()
        } else if pageSeek == nil {
            jumpWithUndo(page)
        }
    }

    private func editProgress(_ editing: Bool) {
        if editing { beginSeek(.slider) }
        else if pageSeek?.source == .slider { finishSeek(commit: true) }
    }

    private func jumpWithUndo(_ page: Int) {
        guard store.reading == volume.id, (0..<volume.count).contains(page), !pages.contains(page) else { return }
        cancelTurn()
        jumpOrigin = Location(volume: volume.id, page: start)
        jump(page)
    }

    private func undoJumpButton(_ origin: Location) -> some View {
        Button {
            guard store.reading == origin.volume else { return }
            cancelTurn()
            jumpOrigin = nil
            jump(origin.page)
        } label: {
            Label("撤销跳页", systemImage: "arrow.uturn.backward")
                .miFont(13, .medium)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .contentShape(Capsule())
        }
        .buttonStyle(ReaderPressStyle())
        .boomGlassEffect(in: Capsule())
        .accessibilityHint("返回第 \(origin.page + 1) 页")
    }

    private func jump(_ page: Int) {
        resetZoom()
        if book.mode == .scrolling { scrollPosition.scrollTo(id: Location(volume: volume.id, page: page), anchor: .top) }
        else if page != volume.page { loadedKey = nil; prefetchedKey = nil }
        store.land(page)
    }

    private func complete() {
        guard !finished else { return }
        if let next { cross(next, forward: true) }
        else {
            autoTurnEnabled = false
            queued.removeAll()
            store.finish()
            finished = true
        }
    }

    private func cross(_ target: Volume, forward: Bool) {
        guard !crossing else { return }
        crossing = true
        let token = generation
        crossingTask = Task {
            defer { if token == generation { crossing = false } }
            do {
                let page = forward ? 0 : target.count - 1
                var prepared = [Int: CGImage]()
                for index in try await preparePages(in: target, at: page) {
                    prepared[index] = try await store.pageCache.image(target, page: index)
                }
                try Task.checkCancellation()
                guard store.reading == volume.id else { return }
                failedVolume = nil
                loadedKey = nil
                automaticDestination = target.id
                if book.mode == .scrolling { scrollPosition.scrollTo(id: Location(volume: target.id, page: page), anchor: .top) }
                store.crossVolume(target, page: page, label: "已进入" + book.label(target), prepared: prepared, forward: forward)
            } catch {
                if !Task.isCancelled {
                    queued.removeAll()
                    failedVolume = target
                    problem = "无法进入" + book.label(target) + "。 " + error.localizedDescription
                }
            }
        }
    }

    private func setZoom(_ requested: CGFloat, in size: CGSize, around point: CGPoint? = nil,
                         interactive: Bool = false, reset: Bool = false) {
        guard !crossing, pageSeek == nil, !scrollHold, requested.isFinite else { return }
        let target = min(maximumZoom, max(1, requested))
        let old = magnification
        guard target != old || reset else { return }
        let focus = point ?? CGPoint(x: size.width / 2, y: size.height / 2)
        if turn != nil || anchor != nil { cancelTurn() }
        let motion: Animation? = interactive && !reduceMotion
            ? .interactiveSpring(response: 0.10, dampingFraction: 1) : zoomMotion
        withAnimation(motion) {
            if book.mode == .scrolling {
                scrollFocus = focus
                scrollZoom = target
                if !interactive { scrollZoomStart = target }
            } else {
                let layout = ReaderZoom(viewport: size, image: bounds(for: size), rightToLeft: book.rightToLeft)
                pan = reset ? .zero : layout.pan(pan, from: old, to: target, around: focus)
                zoom = target
            }
        }
        store.input()
    }

    private func toggleDoubleTapZoom(at point: CGPoint, in size: CGSize) {
        guard gestures.doubleTapZoom, pageInputEnabled else { return }
        let restore = magnification > 1
        setZoom(restore ? 1 : 2, in: size, around: point, reset: restore)
    }

    private func shift(_ initial: CGSize, by delta: CGSize, size: CGSize) {
        let layout = ReaderZoom(viewport: size, image: bounds(for: size), rightToLeft: book.rightToLeft)
        let moved = CGSize(width: initial.width + delta.width, height: initial.height + delta.height)
        pan = layout.clamped(moved, at: zoom)
        store.input()
    }

    private func resetZoom() { zoom = 1; pan = .zero }

    private func handleKey(_ key: UInt16, size: CGSize) -> Bool {
        guard store.panel == nil else { return false }
        guard thoughtPage == nil else { return false }
        if pageSeek != nil && key == 53 { finishSeek(commit: false); return true }
        if readerPanel != nil {
            if key == 53 { dismissPanel(); return true }
            return false
        }
        if key == 53 {
            if store.controlsVisible { toggleControls() } else { closeReader(nil) }
            return true
        }
        guard pageInputEnabled else { return true }
        switch key {
        case 123: step(verticalTurning ? -1 : -direction)
        case 124: step(verticalTurning ? 1 : direction)
        case 49: step(1)
        case 125, 126:
            let delta: CGFloat = key == 125 ? -1 : 1
            let old = pan
            withAnimation(zoomMotion) {
                shift(pan, by: CGSize(width: 0, height: size.height * 0.78 * delta), size: size)
            }
            if pan == old { step((key == 125 ? 1 : -1) * (verticalTurning ? direction : 1)) }
        case 24, 69: setZoom(zoom * 1.25, in: size)
        case 27, 78: setZoom(zoom * 0.8, in: size)
        case 29, 82: setZoom(1, in: size, reset: true)
        default: return false
        }
        return true
    }
}


extension ReaderView {
    private var magnification: CGFloat { book.mode == .scrolling ? scrollZoom : zoom }
    private var maximumZoom: CGFloat { book.mode == .scrolling ? 3 : 5 }

    private func show(_ panel: ReaderPanel?) {
        controlsOpeningTap = nil
        pendingThought = nil
        store.input()
        readerPanel = panel
        if panel != nil { pageSeek = nil }
    }

    private func syncAIImages() {
        if !aiDisplayLocked {
            aiImages = pageAI.showOriginal ? [:] : pageAI.displayed.merging(preloadedAI) { _, preloaded in preloaded }
        }
    }

    private func loadPreloadedAI(_ key: PreloadedReadKey) async {
        let results = BookAIResults(directory: store.aiPreloadDirectory(for: book.id))
        var files = [AIPageLocation: URL]()
        if !key.locations.isEmpty, let plan = results.selectedPlan {
            for item in book.volumes {
                let locations = key.locations.filter { $0.volume == item.id }
                guard !locations.isEmpty, let revision = try? BookAIResults.sourceRevision(item) else { continue }
                for location in locations {
                    files[location] = results.file(plan: plan, volume: item, revision: revision, page: location.page)
                }
            }
        }
        let images = files.isEmpty ? [:] : await PageAIEngine.preloadedImages(files)
        guard !Task.isCancelled, key == preloadReadKey else { return }
        preloadedAI = images
        loadedPreload = key
        syncAIImages()
    }

    private func preloadConfirmationText(services: [String], bytes: Int) -> String {
        var paragraphs = [String]()
        if !services.isEmpty {
            let destinations = Set(services).sorted().joined(separator: "、")
            let total = book.volumes.reduce(0) { $0 + $1.count }
            paragraphs.append(AppText.format("预加载会将本书最多 \(total) 页发送给 \(destinations)。服务商可能按请求收费。"))
        }
        if bytes > 0 {
            let size = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
            paragraphs.append(AppText.format("首次使用需要下载约 \(size) 的本机模型。"))
        }
        return paragraphs.joined(separator: "\n\n")
    }

    private func requestPreload(_ mode: BookAIPlan.Mode) {
        guard !store.isPrivate, !bookPreload.running else { return }
        pageAI.message = nil
        let plan = BookAIPlan(requests: mode.operations.map(pageAI.request))
        do {
            let services = try plan.remoteServices()
            let bytes = plan.downloads.reduce(0) { $0 + $1.1 }
            if services.isEmpty, bytes == 0 { startPreload(plan) }
            else { pendingAI = .preload(plan, services: services, downloadBytes: bytes) }
        } catch { pageAI.message = error.localizedDescription }
    }

    private func startPreload(_ plan: BookAIPlan) {
        guard !store.isPrivate, !bookPreload.running else { return }
        for (operation, _) in plan.downloads { PageAIEngine.approveModelDownload(for: operation) }
        pageAI.showOriginal = false
        bookPreload.start(plan, book: book, in: store)
    }

    private var aiConfirmationPresented: Binding<Bool> {
        Binding(get: { pendingAI != nil }, set: { if !$0 { pendingAI = nil } })
    }

    private func needsModelDownload(_ request: PageAIRequest) -> Bool {
        guard request.provider == .local,
              let bytes = PageAIEngine.modelDownloadSizeIfNeeded(for: request.operation, enhancer: request.enhancer) else { return false }
        pendingAI = .download(request, bytes: bytes)
        return true
    }

    private func setAIEnabled(_ operation: PageAIOperation, _ enabled: Bool) {
        if enabled, needsModelDownload(pageAI.request(operation)) { return }
        pageAI.setEnabled(operation, enabled)
    }

    private func selectAIProvider(_ operation: PageAIOperation, _ provider: PageAIProvider) {
        guard provider != pageAI.request(operation).provider else { return }
        let request = PageAIRequest(operation: operation, provider: provider, address: "", enhancer: pageAI.enhancer)
        if pageAI.isEnabled(operation), needsModelDownload(request) { return }
        pageAI.setProvider(operation, provider)
    }

    private func selectEnhancer(_ enhancer: PageAIEnhancer) {
        guard enhancer != pageAI.enhancer else { return }
        var request = pageAI.request(.enhance)
        request.enhancer = enhancer
        if pageAI.enhanceEnabled, needsModelDownload(request) { return }
        pageAI.enhancer = enhancer
    }

    private func confirmAI(_ confirmation: AIConfirmation) {
        pendingAI = nil
        switch confirmation {
        case let .download(request, _):
            PageAIEngine.approveModelDownload(for: request.operation)
            if request.operation == .enhance { pageAI.enhancer = request.enhancer }
            pageAI.setProvider(request.operation, .local)
            pageAI.setEnabled(request.operation, true)
        case let .upload(request):
            guard aiReady, pageAI.isEnabled(request.operation),
                  pageAI.request(request.operation).account == request.account else { return }
            pageAI.approve(request)
            pageAI.process(request, volume: volume, pages: pages)
        case let .preload(plan, _, _):
            startPreload(plan)
        }
    }

    private func runAI(_ operation: PageAIOperation) {
        guard aiReady, pageAI.isEnabled(operation) else { return }
        let request = pageAI.request(operation)
        guard request.provider != .local else { return }
        do {
            if request.provider == .custom { _ = try request.endpoint() }
            if request.provider == .replicate, try request.readKey() == nil {
                throw PageAIError("请先在 AI 面板配置 Replicate API Key。")
            }
            if !pageAI.approved(request) {
                pendingAI = .upload(request)
            } else {
                pageAI.process(request, volume: volume, pages: pages)
            }
        } catch { pageAI.message = error.localizedDescription }
    }

    private func dismissPanel() {
        show(readerPanel == .paper ? .options : nil)
    }

    private func readerChrome(_ size: CGSize) -> some View {
        let width = min(800 * controlScale, size.width - 36)
        let height = 52 * controlScale
        let topInset = height + 32
        let bottomInset = Self.controlsHeight * controlScale + 32
        return ZStack(alignment: .top) {
            if menuVisible && (book.mode != .scrolling || readerPanel != nil) {
                Color.clear.contentShape(Rectangle())
                    .gesture(SpatialTapGesture().onEnded { tap in
                        guard pageSeek == nil else { return }
                        if readerPanel != nil { show(nil) }
                        else { closeControls(at: tap.location, in: size) }
                    })
                    .accessibilityHidden(true)
            }
            ZStack(alignment: .top) {
                if let panel = readerPanel {
                    let atBottom = panel == .pages
                    let side: Alignment = atBottom ? .bottomTrailing : panel == .volumes ? .topLeading : .topTrailing
                    let anchor: UnitPoint = atBottom ? .bottomTrailing : panel == .volumes ? .topLeading : .topTrailing
                    let panelHeight = max(200, size.height - topInset - (atBottom ? bottomInset : 18))
                    let panelScale = min(controlScale, max(1, panelHeight / 400))
                    readerPanelBody(panel, maxHeight: panelHeight / panelScale)
                        .readerTypography(layoutScale: panelScale)
                        .scaleEffect(panelScale, anchor: anchor)
                        .id(panel)
                        .transition(GlassPresentation.transition(anchor: anchor, offset: atBottom ? 8 : -8,
                                                                 reduceMotion: reduceMotion))
                        .frame(width: atBottom ? Self.controlsWidth * controlScale : width, alignment: side)
                        .padding(.top, atBottom ? 0 : topInset)
                        .padding(.bottom, atBottom ? bottomInset : 0)
                        .frame(maxHeight: .infinity, alignment: atBottom ? .bottom : .top)
                        .zIndex(1)
                }
            }
            .allowsHitTesting(readerPanel != nil)
            .animation(GlassPresentation.motion(opening: readerPanel != nil, reduceMotion: reduceMotion), value: readerPanel)
            VStack {
                GlassPresentationLayer(isPresented: menuVisible && (pageSeek == nil || pageSeek?.source == .slider),
                                       anchor: .top, offset: -8) {
                    toolbar(size)
                        .frame(width: width / controlScale, height: 52)
                        .boomGlassEffect(in: Capsule())
                        .scaleEffect(controlScale, anchor: .top)
                }
                Spacer(minLength: 0)
                GlassPresentationLayer(isPresented: readerPanel == .pages ||
                                       (readerPanel == nil && (menuVisible || pageSeek?.showsProgress == true)),
                                       anchor: .bottom) {
                    controls.scaleEffect(controlScale, anchor: .bottom)
                }
            }
            .readerTypography(layoutScale: controlScale)
            .padding(.vertical, 20)
        }
        .frame(width: size.width, height: size.height, alignment: .top)
    }

    private func toolbar(_ size: CGSize) -> some View {
        let expanded = readerPanel?.isSettings == true
        let volumesOpen = readerPanel == .volumes
        return HStack(spacing: 3) {
            ReaderButton(icon: "chevron.backward", title: "返回", pressOffset: -4) { closeReader(nil) }
            ReaderToolbarButton(motion: .transform(y: -3)) {
                show(nil)
                if !store.isPrivate { store.panel = .book(book.id) }
            } label: {
                BookTitle(info: book.info, size: 14, maxLogoWidth: 68, weight: .semibold)
                    .padding(.horizontal, 8).frame(height: 36)
                    .contentShape(Capsule())
            }
            .disabled(store.isPrivate)
            .accessibilityHint("打开书籍信息")
            .help("书籍信息")
            Button {
                show(volumesOpen ? nil : .volumes)
            } label: {
                HStack(spacing: 7) {
                    Text(book.label(volume)).miFont(12, .medium).fixedSize()
                        .foregroundStyle(volumesOpen ? Color.white : .secondary)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(volumesOpen ? 180 : 0))
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.20), value: volumesOpen)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 8).frame(height: 36)
                .foregroundStyle(volumesOpen ? Color.white : .primary)
                .background(volumesOpen ? Color.boom : .clear, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(ReaderPressStyle())
            .accessibilityAddTraits(volumesOpen ? .isSelected : [])
            .accessibilityHint(volumesOpen ? "关闭分卷目录" : "打开分卷目录")
            .help("分卷目录")
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                ReaderButton(icon: "minus.magnifyingglass", title: "缩小", motion: .transform(scale: 0.84)) {
                    setZoom(magnification * 0.8, in: size)
                }
                    .disabled(magnification <= 1)
                ReaderToolbarButton(motion: .transform(y: -2)) {
                    setZoom(1, in: size, reset: true)
                } label: {
                    ReaderZoomLabel(scale: magnification)
                        .miFont(12, .medium).monospacedDigit().fixedSize()
                        .frame(minWidth: 40, minHeight: 34).contentShape(Capsule())
                }.help("还原缩放")
                ReaderButton(icon: "plus.magnifyingglass", title: "放大", motion: .transform(scale: 1.16)) {
                    setZoom(magnification * 1.25, in: size)
                }
                    .disabled(magnification >= maximumZoom)
            }.fixedSize()
            Divider().frame(height: 20).padding(.horizontal, 5)
            if !store.isPrivate {
                ReaderButton(icon: "sparkles", title: "AI 增强", selected: readerPanel == .ai, motion: .sparkle) {
                    show(readerPanel == .ai ? nil : .ai)
                }
            }
            ReaderSettingsButton(selected: expanded) {
                show(expanded ? nil : .options)
            }
            ReaderButton(icon: isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                         title: isFullScreen ? "退出全屏" : "进入全屏",
                         motion: .transform(scale: isFullScreen ? 0.84 : 1.16)) {
                show(nil)
                NSApp.mainWindow?.toggleFullScreen(nil)
            }
        }
        .padding(.horizontal, 10)
    }

    private func readerPanelBody(_ panel: ReaderPanel, maxHeight: CGFloat) -> some View {
        let preferredHeight: CGFloat = switch panel {
        case .volumes: min(440, 84 + CGFloat(book.volumes.count) * 66)
        case .pages: 492
        case .options: 700
        case .paper: layoutMode == .spread ? 516 : 386
        case .ai: 478
        }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                if panel == .paper {
                    ReaderButton(icon: "chevron.backward", title: "返回阅读设置") { show(.options) }
                }
                Text(LocalizedStringKey(panel.rawValue)).miFont(16, .semibold)
                Spacer()
                ReaderButton(icon: "xmark", title: "关闭面板") { show(nil) }
            }
            switch panel {
            case .volumes:
                VolumePicker(book: book, volumeID: volume.id) { item in
                    show(nil)
                    if item.id != volume.id { cancelTurn(); store.open(item) }
                }
            case .pages:
                PagePicker(volume: volume, visiblePages: pages, thoughts: store.shelf.pageThoughts?[volume.id] ?? [:],
                           canWrite: canWriteThought(at: currentPageLocation),
                           write: { openThoughtFromPicker(at: currentPageLocation.page) },
                           editThought: openThoughtFromPicker) { index in
                    show(nil)
                    jumpWithUndo(index)
                }
            case .ai:
                ReaderAIPanel(state: pageAI, canProcess: aiReady,
                              hasPreview: pageAI.hasPreview(volume: volume.id, pages: pages) ||
                                  pages.contains { preloadedAI[AIPageLocation(volume: volume.id, page: $0)] != nil },
                              bookID: book.id, startPreload: requestPreload,
                              clearPreload: { try bookPreload.clear(for: book.id, in: store) },
                              process: runAI, setEnabled: setAIEnabled,
                              selectProvider: selectAIProvider, selectEnhancer: selectEnhancer)
            case .options, .paper:
                ScrollView {
                    if panel == .paper {
                        PaperOptions(mode: layoutMode)
                    } else {
                        ReaderOptions(mode: preference(\.mode), direction: preference(\.readingDirection),
                                      separateCover: Binding(get: { volume.separateCover }, set: { value in
                            cancelTurn()
                            var changed = book
                            if let index = book.volumes.firstIndex(where: { $0.id == volume.id }) {
                                changed.volumes[index].separateCover = value
                                store.edit(changed)
                            }
                        }), fit: $fit, scrollAlignment: $scrollAlignment, scrollWidth: $scrollWidth,
                                      background: $background, brightness: $brightness,
                                      showPageNumbers: $showPageNumbers, coverBlur: $coverBlur,
                                      autoTurnEnabled: $autoTurnEnabled,
                                      autoTurnSeconds: Binding(get: { autoTurnInterval }, set: { value in
                            let range = ReaderOptions.autoTurnRange
                            storedAutoTurnSeconds = min(range.upperBound, max(range.lowerBound, value))
                        })) { show(.paper) }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .id(panel)
            }
        }
        .padding(.horizontal, 18).padding(.top, 10).padding(.bottom, 18)
        .frame(width: panel.width, height: min(maxHeight, preferredHeight), alignment: .top)
        .boomGlassEffect(in: RoundedRectangle(cornerRadius: 24))
        .contentShape(RoundedRectangle(cornerRadius: 24))
        .shadow(color: .black.opacity(0.10), radius: 16, y: 6)
    }

    private func preference<T>(_ key: WritableKeyPath<Book, T>) -> Binding<T> {
        Binding(get: { book[keyPath: key] }, set: { value in
            var edited = book
            edited[keyPath: key] = value
            store.edit(edited)
        })
    }

    private var controls: some View {
        let vertical = book.mode != .scrolling && verticalTurning
        let order = book.rightToLeft ? -1 : 1
        let location = currentPageLocation
        let marked = volume.marks.contains(location.page)
        let pageCue = vertical ? CGSize(width: 0, height: order == direction ? 4 : -4) : CGSize(width: 4, height: 0)
        return HStack(spacing: 14) {
            ReaderToolbarButton(motion: .transform(x: -pageCue.width, y: -pageCue.height)) { step(-order) } label: {
                Image(systemName: vertical ? (order == direction ? "chevron.up" : "chevron.down") : "chevron.left")
                    .frame(width: 30, height: 30)
            }.accessibilityLabel(LocalizedStringKey(order == 1 ? "上一页" : "下一页"))
                .disabled(readerPanel != nil)
            ReaderProgressSlider(volume: volume, page: start, target: pageSeek?.target, rightToLeft: book.rightToLeft,
                                 select: selectProgress, edit: editProgress)
                .disabled(readerPanel != nil)
                .allowsHitTesting(readerPanel == nil)
            Text("\((pageSeek?.target ?? start) + 1) / \(volume.count)").miFont(13).monospacedDigit().fixedSize()
            ReaderButton(icon: marked ? "bookmark.fill" : "bookmark",
                         title: marked ? "移除书签" : "添加书签", selected: marked) {
                setPageBookmark(!marked, at: location)
            }
            .disabled(readerPanel != nil || pageSeek != nil || !canAct(on: location))
            ReaderButton(icon: readerPanel == .pages ? "square.grid.2x2.fill" : "square.grid.2x2",
                         title: ReaderPanel.pages.rawValue, selected: readerPanel == .pages) {
                show(readerPanel == .pages ? nil : .pages)
            }
            .disabled(pageSeek != nil)
            ReaderToolbarButton(motion: .transform(x: pageCue.width, y: pageCue.height)) { step(order) } label: {
                Image(systemName: vertical ? (order == direction ? "chevron.down" : "chevron.up") : "chevron.right")
                    .frame(width: 30, height: 30)
            }.accessibilityLabel(LocalizedStringKey(order == 1 ? "下一页" : "上一页"))
                .disabled(readerPanel != nil)
        }
        .font(.system(size: 15, weight: .medium))
        .padding(.horizontal, 12).frame(maxWidth: Self.controlsWidth, minHeight: Self.controlsHeight)
        .boomGlassEffect(in: Capsule())
    }

    private var endCard: some View {
        VStack(spacing: 15) {
            Text("已读完\(book.label(volume))").miFont(18, .semibold)
            HStack {
                Button("返回末页") { finished = false; store.input() }
                Button("关闭阅读器") { closeReader(nil) }
            }.buttonStyle(.glassCapsule)
        }.padding(26).boomGlassEffect(in: RoundedRectangle(cornerRadius: 22))
    }

    private func continuous(_ size: CGSize) -> some View {
        let column = ReaderScrollColumn(viewportWidth: size.width, widthFraction: scrollWidth,
                                        zoom: displayedScrollZoom, alignment: scrollAlignment)
        let alignment: Alignment = switch scrollAlignment {
        case .left: .topLeading
        case .center: .top
        case .right: .topTrailing
        }
        return ScrollView([.horizontal, .vertical]) {
            LazyVStack(spacing: 0) {
                ForEach(book.volumes) { item in
                    ForEach(0..<item.count, id: \.self) { index in
                        let location = Location(volume: item.id, page: index)
                        AsyncPage(volume: item, index: index, pixels: 3000, paperZoom: displayedScrollZoom,
                                  replacement: aiImages[AIPageLocation(volume: item.id, page: index)],
                                  monochromeStrength: monochrome.adjustment,
                                  coverBlur: index == 0 ? coverBlur : .off) {
                            visibleLocations.insert(location)
                            updatePosition()
                        }
                        .frame(width: column.pageWidth)
                        .overlay(alignment: .bottomTrailing) {
                            if showPageNumbers && visibleLocations.contains(location) {
                                ReaderPageNumber(index: index, appearance: pageNumbers.appearance)
                            }
                        }
                        .onDisappear { visibleLocations.remove(location) }
                        .id(location)
                    }
                }
                Button("读完本书") { complete() }
                    .buttonStyle(.glassCapsuleProminent).padding(.vertical, 75)
            }
            .scrollTargetLayout()
            .frame(width: column.contentWidth, alignment: alignment)
        }
        .scrollDisabled(readerPanel != nil || scrollHold || pageSeek != nil || thoughtPage != nil || finished || problem != nil)
        .scrollPosition($scrollPosition, anchor: .top)
        .background {
            ScrollZoomFrames(scale: scrollZoom) { scale in
                let next = ReaderScrollColumn(viewportWidth: size.width, widthFraction: scrollWidth,
                                              zoom: scale, alignment: scrollAlignment)
                let offset = next.offset(scrollPosition.point ?? scrollOffset, from: column, around: scrollFocus)
                displayedScrollZoom = scale
                scrollPosition.scrollTo(point: offset)
            }
        }
        .onChange(of: scrollWidth) { previous, _ in
            let before = ReaderScrollColumn(viewportWidth: size.width, widthFraction: previous,
                                            zoom: displayedScrollZoom, alignment: scrollAlignment)
            let focus = CGPoint(x: size.width / 2, y: 0)
            scrollPosition.scrollTo(point: column.offset(scrollPosition.point ?? scrollOffset, from: before, around: focus))
        }
        .onScrollGeometryChange(for: CGPoint.self) { $0.contentOffset } action: { _, offset in
            scrollOffset = offset
        }
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            scrollPullDistance(geometry)
        } action: { _, distance in
            guard scrollPhase == .interacting, scrollZoom == 1, pageInputEnabled else { return }
            if abs(distance) >= ReaderTurnGesture.activationDistance, bookmarkPull.session == nil {
                let edgeVolume = distance > 0 ? book.volumes.first : book.volumes.last
                if let edgeVolume {
                    let location = Location(volume: edgeVolume.id, page: distance > 0 ? 0 : edgeVolume.count - 1)
                    if visibleLocations.contains(location) {
                        bookmarkPull.session = makePagePull(at: location, distance: distance)
                    }
                }
            }
            bookmarkPull.session?.distance = distance
        }
        .overlay { ScrollPullFeedback(pull: bookmarkPull) }
        .accessibilityAction(named: "写想法") { openThought(at: currentPageLocation) }
        .onAppear {
            scrollPosition.scrollTo(id: Location(volume: volume.id, page: volume.page), anchor: .top)
            scrollReady = true
        }
        .onChange(of: scrollTo) { updatePosition() }
        .onChange(of: readKey) { dequeue() }
        .onScrollPhaseChange { oldPhase, phase, context in
            if oldPhase == .interacting && phase != .interacting && bookmarkPull.session != nil {
                finishPagePull(distance: scrollZoom == 1 && pageInputEnabled ? scrollPullDistance(context.geometry) : nil)
            }
            scrollPhase = phase
            store.input()
        }
        .simultaneousGesture(SpatialTapGesture().onEnded { tap in
            guard readerPanel == nil, thoughtPage == nil, pageSeek == nil, !scrollHold else { return }
            if store.controlsVisible { closeControls(at: tap.location, in: size) }
            else { openControls(at: tap.location) }
        })
        .simultaneousGesture(scrollSeekGesture(size: size), isEnabled: gestures.holdDragEnabled && !menuVisible)
        .onChange(of: scrollHold) {
            if !scrollHold && pageSeek?.source == .scrolling {
                Task { @MainActor in
                    await Task.yield()
                    if !scrollHold && pageSeek?.source == .scrolling { finishSeek(commit: false) }
                }
            }
        }
        .simultaneousGesture(MagnifyGesture().onChanged { value in
            guard pageInputEnabled else { return }
            setZoom(scrollZoomStart * value.magnification, in: size, around: value.startLocation, interactive: true)
        }.onEnded { _ in scrollZoomStart = scrollZoom })
    }

    private func isControlsTap(_ point: CGPoint, in size: CGSize) -> Bool {
        let span = along(size)
        let position = verticalTurning ? point.y : point.x
        return zoom > 1 || abs(position - span / 2) < span * 0.16
    }

    private func openControls(at point: CGPoint) {
        guard pageInputEnabled else { return }
        toggleControls()
        if gestures.doubleTapZoom {
            controlsOpeningTap = ReaderTap(point: point, time: ProcessInfo.processInfo.systemUptime)
        }
    }

    private func closeControls(at point: CGPoint, in size: CGSize) {
        // The second click lands on the backdrop after the first click shows the toolbar.
        let tap = ReaderTap(point: point, time: ProcessInfo.processInfo.systemUptime)
        let shouldZoom = gestures.doubleTapZoom &&
            controlsOpeningTap?.pairs(with: tap, within: NSEvent.doubleClickInterval) == true
        toggleControls()
        if shouldZoom { toggleDoubleTapZoom(at: point, in: size) }
    }

    private func toggleControls() {
        guard pageSeek == nil, !scrollHold else { return }
        controlsOpeningTap = nil
        pendingThought = nil
        if store.controlsVisible { readerPanel = nil }
        store.controlsVisible.toggle()
        store.input()
    }

    private func completeBookmarkPull(_ session: PagePullSession) {
        guard pageInputEnabled else { return }
        setPageBookmark(!session.wasBookmarked, at: session.location)
    }

    private func setPageBookmark(_ marked: Bool, at location: Location) {
        guard canAct(on: location), store.setBookmark(marked, volume: location.volume, page: location.page) else { return }
        store.input()
        bookmarkAdded = marked
        bookmarkNotice = Date()
    }

    private var currentPageLocation: Location {
        Location(volume: volume.id, page: book.mode == .scrolling ? volume.page : start)
    }

    private var readyThought: Location? {
        guard let location = pendingThought, location.volume == volume.id, problem == nil,
              store.panel == nil, canAct(on: location) else { return nil }
        return location
    }

    private func openThoughtFromPicker(at page: Int) {
        guard store.reading == volume.id, problem == nil, (0..<volume.count).contains(page) else { return }
        let location = Location(volume: volume.id, page: page)
        show(nil)
        if book.mode == .scrolling {
            if page != volume.page { jumpWithUndo(page) }
            openThought(at: location)
        } else if pages.contains(page), canAct(on: location) {
            openThought(at: location)
        } else {
            jumpWithUndo(page)
            pendingThought = location
        }
    }

    private func openThought(at location: Location) {
        guard thoughtPage == nil, canWriteThought(at: location) else { return }
        pendingThought = nil
        store.input()
        thoughtDraft = store.shelf.pageThoughts?[location.volume]?[location.page] ?? ""
        thoughtSaveFailed = false
        thoughtPullBack = 0
        closingThought = nil
        store.controlsVisible = false
        withAnimation(zoomMotion) { thoughtPage = location }
    }

    private func scrollThoughtEditor(at location: Location, in size: CGSize) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text("第 \(location.page + 1) 页").miFont(13, .medium).foregroundStyle(.secondary)
                Spacer()
                Button("完成", action: closeThought).buttonStyle(.glassCapsule)
            }
            .padding(.horizontal, 12).padding(.top, 10)
            PageThoughtEditor(text: $thoughtDraft, editing: thoughtPage == location,
                              closing: closingThought?.location == location, saveFailed: thoughtSaveFailed,
                              dismissDrag: thoughtDismissDrag(pullBackThought), pullBack: pullBackThought,
                              close: closeThought, save: { saveThoughtDraft() })
        }
        .frame(width: min(520, size.width - 36), height: min(280, size.height * 0.45))
        .background(Color(nsColor: .windowBackgroundColor), in: .rect(cornerRadius: 20))
        .clipShape(.rect(cornerRadius: 20))
        .shadow(color: .black.opacity(0.26), radius: 16, y: 5)
        .offset(y: thoughtPullBack)
    }

    private func canWriteThought(at location: Location) -> Bool {
        if book.mode != .scrolling { return canAct(on: location) }
        guard store.reading == volume.id, !crossing, problem == nil,
              let target = book.volumes.first(where: { $0.id == location.volume }) else { return false }
        return (0..<target.count).contains(location.page)
    }

    @discardableResult
    private func saveThoughtDraft() -> Bool {
        guard let location = thoughtPage else { return true }
        let previous = store.shelf.pageThoughts?[location.volume]?[location.page] ?? ""
        let draft = thoughtDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : thoughtDraft
        let saved = draft == previous || store.saveThought(draft, volume: location.volume, page: location.page)
        thoughtSaveFailed = !saved
        return saved
    }

    private func closeThought() {
        guard let location = thoughtPage, saveThoughtDraft() else {
            withAnimation(zoomMotion) { thoughtPullBack = 0 }
            return
        }
        let animation = UUID()
        closingThought = (location, animation)
        withAnimation(zoomMotion) {
            thoughtPage = nil
            thoughtPullBack = 0
        } completion: {
            if closingThought?.animation == animation { closingThought = nil }
        }
    }

    private func pullBackThought(_ distance: CGFloat, ended: Bool) {
        guard thoughtPage != nil else { return }
        if !ended { thoughtPullBack = max(0, distance) }
        else if ReaderBookmarkGesture.commits(distance) { closeThought() }
        else { withAnimation(zoomMotion) { thoughtPullBack = 0 } }
    }

    private func thoughtMotion(at location: Location, height: CGFloat, enabled: Bool) -> some ViewModifier {
        ThoughtPageMotion(pull: bookmarkPull, location: location, height: height, enabled: enabled,
                          editing: thoughtPage == location, closing: closingThought?.location == location,
                          pullBackDistance: thoughtPullBack, text: $thoughtDraft, saveFailed: thoughtSaveFailed,
                          pullBack: pullBackThought, close: closeThought, save: { saveThoughtDraft() })
    }

    private func canAct(on location: Location) -> Bool {
        guard store.reading == volume.id, !crossing, turn == nil else { return false }
        if book.mode == .scrolling { return visibleLocations.contains(location) }
        return aiReady && location.volume == volume.id && pages.contains(location.page)
    }

    private func handleBookmarkPull(_ gesture: PageInput.BookmarkPull, at origin: CGPoint,
                                    view: CGSize, frame: CGSize) -> Bool {
        let enabled = pageInputEnabled && aiReady && !verticalTurning && !crossing &&
            turn == nil && zoom == 1 && frame.height <= view.height + 1
        switch gesture {
        case let .changed(distance):
            guard enabled, startPagePull(at: origin, view: view, frame: frame, distance: distance) else { return false }
            bookmarkPull.session?.distance = distance
        case let .ended(distance):
            guard bookmarkPull.session != nil || (enabled && startPagePull(at: origin, view: view, frame: frame,
                                                                          distance: distance)) else { return false }
            finishPagePull(distance: enabled ? distance : nil)
        case .cancelled:
            finishPagePull(distance: nil)
        }
        return true
    }

    private func startPagePull(at origin: CGPoint, view: CGSize, frame: CGSize, distance: CGFloat) -> Bool {
        if bookmarkPull.session != nil { return true }
        let layout = ReaderZoom(viewport: view, image: frame, rightToLeft: book.rightToLeft)
        let localX = origin.x - (view.width - frame.width) / 2 - layout.origin.width - pan.width
        guard let page = ReaderBookmarkGesture.page(at: localX, in: sheetPages(pages, height: frame.height)) else { return false }
        bookmarkPull.session = makePagePull(at: Location(volume: volume.id, page: page), distance: distance)
        return true
    }

    private func makePagePull(at location: Location, distance: CGFloat) -> PagePullSession {
        let wasBookmarked = store.shelf.locate(location.volume).map { index in
            store.shelf.books[index.book].volumes[index.volume].marks.contains(location.page)
        } ?? false
        return PagePullSession(location: location, distance: distance, wasBookmarked: wasBookmarked)
    }

    private func scrollPullDistance(_ geometry: ScrollGeometry) -> CGFloat {
        let top = -geometry.contentInsets.top
        let bottom = max(top, geometry.contentSize.height + geometry.contentInsets.bottom - geometry.containerSize.height)
        return max(0, top - geometry.contentOffset.y) - max(0, geometry.contentOffset.y - bottom)
    }

    private func finishPagePull(distance: CGFloat?) {
        let session = bookmarkPull.session
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.24)) {
            if let session, session.action == .thought, let distance,
               ReaderBookmarkGesture.commits(distance * session.action.direction) {
                openThought(at: session.location)
            }
            bookmarkPull.session = nil
        }
        guard let session, session.action == .bookmark, let distance,
              ReaderBookmarkGesture.commits(distance * session.action.direction) else { return }
        completeBookmarkPull(session)
    }

    private func scrollSeekGesture(size: CGSize) -> some Gesture {
        LongPressGesture(minimumDuration: ReaderGestures.holdDuration, maximumDistance: ReaderGestures.holdTolerance)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .updating($scrollHold) { value, held, _ in
                if case .second(true, _) = value { held = true }
            }
            .onChanged { value in
                guard case .second(true, let drag?) = value else { return }
                if pageSeek == nil { beginSeek(.scrolling, origin: drag.startLocation) }
                if pageSeek?.source == .scrolling { updateSeek(at: drag.location, size: size) }
            }
            .onEnded { value in
                guard pageSeek?.source == .scrolling else { return }
                if case .second(true, let drag?) = value {
                    updateSeek(at: drag.location, size: size)
                    finishSeek(commit: true)
                } else { finishSeek(commit: false) }
            }
    }

    private func updatePosition() {
        guard pageSeek == nil, thoughtPage == nil, !scrollHold, scrollReady,
              let location = scrollTo, visibleLocations.contains(location),
              let current = store.reading, let at = store.shelf.locate(current),
              let target = book.volumes.first(where: { $0.id == location.volume }) else { return }
        if current != target.id {
            guard let dest = store.shelf.locate(target.id) else { return }
            automaticDestination = target.id
            store.crossVolume(target, page: location.page, label: "已进入" + book.label(target),
                              prepared: [:], forward: dest.volume > at.volume)
        }
        store.didDisplay()
        if store.shelf.books[at.book].volumes[at.volume].page != location.page && current == target.id {
            store.land(location.page)
        }
    }
    fileprivate struct PagePullSession {
        let location: Location
        let action: ReaderBookmarkGesture.Action
        let wasBookmarked: Bool
        var distance: CGFloat

        init(location: Location, distance: CGFloat, wasBookmarked: Bool) {
            self.location = location
            self.action = .init(distance: distance)
            self.wasBookmarked = wasBookmarked
            self.distance = distance
        }
    }

    @Observable fileprivate final class BookmarkPullState {
        fileprivate var session: PagePullSession?
    }

    private struct PagePullMotion: ViewModifier {
        let pull: BookmarkPullState
        let location: Location
        let enabled: Bool

        func body(content: Content) -> some View {
            let session = enabled && pull.session?.location == location && pull.session?.action == .bookmark ? pull.session : nil
            let direction = session?.action.direction ?? 1
            let offset = direction * ReaderBookmarkGesture.offset((session?.distance ?? 0) * direction)
            content.offset(y: offset)
                .background {
                    if let session { PagePullFeedback(session: session) }
                }
                .clipped()
        }
    }

    private struct ThoughtPageMotion: ViewModifier {
        let pull: BookmarkPullState
        let location: Location
        let height: CGFloat
        let enabled: Bool
        let editing: Bool
        let closing: Bool
        let pullBackDistance: CGFloat
        @Binding var text: String
        let saveFailed: Bool
        let pullBack: (CGFloat, Bool) -> Void
        let close: () -> Void
        let save: () -> Void

        func body(content: Content) -> some View {
            let session = pull.session
            let preview = session?.location == location && session?.action == .thought
            let reveal = editing ? max(0, height - pullBackDistance) :
                preview ? min(height, max(0, -(session?.distance ?? 0))) : 0
            content
                .overlay {
                    if enabled && editing {
                        Color.clear.contentShape(Rectangle())
                            .gesture(dismissDrag)
                            .background { ThoughtDismissScroll(pullBack: pullBack) }
                            .accessibilityHidden(true)
                    }
                }
                .overlay(alignment: .bottom) {
                    if enabled && (editing || preview || closing) {
                        PageThoughtEditor(text: $text, editing: editing, closing: closing, saveFailed: saveFailed,
                                          dismissDrag: dismissDrag, pullBack: pullBack, close: close, save: save)
                            .frame(height: height)
                            .offset(y: height)
                            .allowsHitTesting(editing)
                            .accessibilityHidden(!editing)
                    }
                }
                .offset(y: enabled ? -reveal : 0)
                .clipped()
        }

        private var dismissDrag: some Gesture { thoughtDismissDrag(pullBack) }
    }

    private struct ScrollPullFeedback: View {
        let pull: BookmarkPullState

        var body: some View {
            if let session = pull.session { PagePullFeedback(session: session) }
        }
    }

    private struct PagePullFeedback: View {
        let session: PagePullSession

        var body: some View {
            let distance = session.distance * session.action.direction
            let ready = ReaderBookmarkGesture.commits(distance)
            let thought = session.action == .thought
            let title: LocalizedStringKey = if thought {
                ready ? "松手写想法" : "上拉写想法"
            } else if session.wasBookmarked {
                ready ? "松手移除书签" : "下拉移除书签"
            } else {
                ready ? "松手添加书签" : "下拉添加书签"
            }
            let icon = thought ? "square.and.pencil" : (ready != session.wasBookmarked ? "bookmark.fill" : "bookmark")
            Label(title, systemImage: icon)
                .miFont(13, .medium)
                .foregroundStyle(ready ? Color.boom : .secondary)
                .frame(height: ReaderBookmarkGesture.pullDistance)
                .opacity(min(1, max(0, distance / ReaderBookmarkGesture.pullDistance)))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: thought ? .bottom : .top)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

private func thoughtDismissDrag(_ pullBack: @escaping (CGFloat, Bool) -> Void) -> some Gesture {
    DragGesture(coordinateSpace: .global)
        .onChanged { pullBack($0.translation.height, false) }
        .onEnded { pullBack($0.translation.height, true) }
}

private struct PageThoughtEditor<DismissDrag: Gesture>: View {
    @FocusState private var focused: Bool
    @Binding var text: String
    let editing: Bool
    let closing: Bool
    let saveFailed: Bool
    let dismissDrag: DismissDrag
    let pullBack: (CGFloat, Bool) -> Void
    let close: () -> Void
    let save: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Color.secondary.opacity(0.45))
                .frame(width: 30, height: 4)
                .frame(maxWidth: .infinity, minHeight: 24)
                .contentShape(Rectangle())
                .gesture(dismissDrag)
                .background { if editing { ThoughtDismissScroll(pullBack: pullBack) } }
                .accessibilityHidden(true)
            if editing || closing {
                TextEditor(text: $text)
                    .miFont(14)
                    .focused($focused)
                    .accessibilityLabel("写想法")
                    .scrollContentBackground(.hidden)
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text("写下你的想法")
                                .miFont(14)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                                .padding(.horizontal, 5)
                                .padding(.top, 2)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
                if saveFailed { Text("无法保存想法，请重试。").foregroundStyle(.red).padding(.bottom, 8) }
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: editing, initial: true) { focused = editing }
        .task(id: text) {
            guard editing else { return }
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            guard !Task.isCancelled else { return }
            save()
        }
        .onExitCommand(perform: close)
        .accessibilityAction(named: Text("返回")) { close() }
    }
}

private struct ThoughtDismissScroll: NSViewRepresentable {
    let pullBack: (CGFloat, Bool) -> Void

    func makeNSView(context: Context) -> ScrollTarget { ScrollTarget() }

    func updateNSView(_ view: ScrollTarget, context: Context) { view.pullBack = pullBack }

    final class ScrollTarget: NSView {
        var pullBack: (CGFloat, Bool) -> Void = { _, _ in }
        private var monitor: Any?
        private var distance: CGFloat?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            distance = nil
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self else { return event }
                return self.handle(event)
            }
        }

        private func handle(_ event: NSEvent) -> NSEvent? {
            guard let window, event.window === window, event.hasPreciseScrollingDeltas,
                  event.momentumPhase.isEmpty else { return event }
            let phase = event.phase
            if phase == .began {
                let point = convert(event.locationInWindow, from: nil)
                guard visibleRect.contains(point), event.scrollingDeltaY >= abs(event.scrollingDeltaX) else { return event }
                distance = 0
            }
            guard let distance else { return event }
            if phase.contains(.cancelled) {
                self.distance = nil
                pullBack(0, true)
            } else if phase.contains(.ended) {
                self.distance = nil
                pullBack(distance + event.scrollingDeltaY, true)
            } else {
                let next = distance + event.scrollingDeltaY
                self.distance = next
                pullBack(next, false)
            }
            return nil
        }
    }
}

// LazyVStack lays out its new page sizes immediately. Drive both layout and
// scroll position with the same interpolated scale so the focus stays still.
private struct ScrollZoomFrames: View, Animatable {
    var scale: CGFloat
    let apply: (CGFloat) -> Void

    var animatableData: CGFloat {
        get { scale }
        set { scale = newValue }
    }

    var body: some View {
        Color.clear.onChange(of: scale) { apply(scale) }
    }
}

private struct AsyncPage: View {
    @Environment(Library.self) private var store
    let volume: Volume
    let index: Int
    let pixels: Int
    var paperZoom: CGFloat?
    var replacement: CGImage?
    var monochromeStrength: Double?
    var coverBlur = CoverBlurTone.off
    var style = PaperStyle()
    var opened: () -> Void = {}
    @State private var image: CGImage?
    @State private var error: String?
    @State private var retry = 0

    var body: some View {
        Group {
            if let image = replacement ?? image {
                if let paperZoom {
                    let leaf = style.surface(Image(decorative: image, scale: 1), page: index,
                                             textureScale: paperZoom, monochromeStrength: monochromeStrength)
                    if coverBlur != .off, let artwork = self.image {
                        // Keep the scroll row's size while exposing the backdrop around the cover.
                        leaf.scaleEffect(0.94)
                            .background { ReaderCoverBackdrop(artwork: artwork, tone: coverBlur, paper: style) }
                    } else {
                        leaf
                    }
                } else {
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                }
            } else if let error {
                Button("重新载入") { self.error = nil; retry += 1 }.help(error)
            } else {
                Color.clear.aspectRatio(0.68, contentMode: .fit).overlay { ProgressView() }
            }
        }.task(id: retry) {
            do {
                try await store.prepareCloudFile(volume)
                try Task.checkCancellation()
                let page = try await store.pageCache.image(volume, page: index, pixels: pixels)
                try Task.checkCancellation()
                image = page
                opened()
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }.onDisappear { image = nil }
    }
}

private struct PagePicker: View {
    private enum Tab { case pages, bookmarks, thoughts }

    let volume: Volume
    let visiblePages: [Int]
    let thoughts: [Int: String]
    let canWrite: Bool
    let write: () -> Void
    let editThought: (Int) -> Void
    let choose: (Int) -> Void
    @State private var tab: Tab = .pages

    var body: some View {
        VStack {
            ReaderSegments(label: "目录", selection: $tab,
                           options: [(.pages, "全部页面"), (.bookmarks, AppText.format("书签 · \(volume.marks.count)")),
                                     (.thoughts, "想法")])
                .fixedSize(horizontal: false, vertical: true)
            if tab == .thoughts {
                thoughtList
            } else {
                thumbnails
            }
        }
    }

    private var thumbnails: some View {
        let bookmarks = tab == .bookmarks
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 78))], spacing: 12) {
                    ForEach(bookmarks ? volume.marks.sorted() : Array(0..<volume.count), id: \.self) { index in
                        let visible = visiblePages.contains(index)
                        Button { choose(index) } label: {
                            VStack {
                                AsyncPage(volume: volume, index: index, pixels: 200).frame(width: 74, height: 104)
                                    .overlay {
                                        if visible {
                                            RoundedRectangle(cornerRadius: 4).strokeBorder(Color.boom, lineWidth: 2)
                                        }
                                    }
                                Text("第 \(index + 1) 页").miFont(11)
                                    .foregroundStyle(visible ? Color.boom : .primary)
                            }
                        }.buttonStyle(.plain).id(index)
                            .accessibilityAddTraits(visible ? .isSelected : [])
                    }
                }
            }
            .overlay {
                if bookmarks && volume.marks.isEmpty {
                    Text("本章还没有书签").miFont(13).foregroundStyle(.secondary)
                }
            }
            .onChange(of: bookmarks, initial: true) {
                if !bookmarks || volume.marks.contains(volume.page) {
                    proxy.scrollTo(volume.page, anchor: .center)
                } else if let first = volume.marks.min() {
                    proxy.scrollTo(first, anchor: .top)
                }
            }
        }
    }

    private var thoughtList: some View {
        let entries = thoughts.filter { (0..<volume.count).contains($0.key) }.sorted { $0.key < $1.key }
        return VStack(alignment: .trailing, spacing: 8) {
            Button(action: write) {
                Label("写想法", systemImage: "square.and.pencil").miFont(13, .medium)
            }
            .buttonStyle(.glassCapsule)
            .disabled(!canWrite)

            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(entries, id: \.key) { entry in
                        Button { editThought(entry.key) } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("第 \(entry.key + 1) 页").miFont(12, .semibold)
                                        .foregroundStyle(visiblePages.contains(entry.key) ? Color.boom : .primary)
                                    Text(verbatim: entry.value).miFont(13).lineLimit(3)
                                        .foregroundStyle(.secondary)
                                        .multilineTextAlignment(.leading)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.forward").font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.secondary).accessibilityHidden(true)
                            }
                            .padding(10)
                            .background(.primary.opacity(0.05), in: .rect(cornerRadius: 10))
                            .contentShape(.rect(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .overlay {
                if entries.isEmpty {
                    Text("本章还没有想法").miFont(13).foregroundStyle(.secondary)
                }
            }
        }
    }
}

import SwiftUI

struct ReaderView: View {
    @Environment(Library.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("pageAnimation") private var pageAnimation = PageAnimation.curl
    @AppStorage("paperColor") private var background = PaperColor.ink
    @AppStorage("readerCoverBlur") private var coverBlur = CoverBlurTone.off
    @AppStorage("pageFit") private var fit = PaperFit.fit
    @AppStorage("readerBrightness") private var brightness = 1.0
    @AppStorage("readerShowPageNumbers") private var showPageNumbers = false
    @AppStorage("interfaceScale") private var controlScale = ReaderScale.standard
    @AppStorage("readerAutoTurnSeconds") private var storedAutoTurnSeconds = 10
    @State private var autoTurnEnabled = false
    @State private var scrollPhase: ScrollPhase = .idle
    var style = PaperStyle()
    private var monochrome = MangaMonochrome()
    private var gestures = ReaderGestures()
    @State private var readerPanel: ReaderPanel?
    @State private var isFullScreen = false
    @State private var isLandscape = false
    @State private var pageAI = ReaderAIState()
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
    @State private var landscape: [UUID: IndexSet] = [:]
    @State private var problem: String?
    @State private var retry = 0
    @State private var loadedKey: String?
    @State private var prefetchedKey: String?
    @State private var panningDrag = false
    @State private var turn: Turn?
    @State private var progress = PageTurnProgress()
    @State private var anchor: CGPoint?
    @State private var pan = CGSize.zero
    @State private var panStart = CGSize.zero
    @State private var zoom: CGFloat = 1
    @State private var animating = false
    @State private var generation = 0
    @State private var queued = [Int]()
    @State private var pageSeek: PageSeek?
    @State private var jumpOrigin: Location?
    @State private var bookmarkNotice: Date?
    @State private var bookmarkPull = BookmarkPullState()
    @GestureState private var scrollHold = false
    private struct Location: Hashable {
        let volume: UUID
        let page: Int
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
        let destination: Int
        let side: CGFloat
        let corner: CGFloat
        var fromTrackpad = false
    }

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

        var title: String {
            switch self {
            case let .download(request, _): "下载\(request.operation.title)模型？"
            case .upload: "将当前漫画页发送给 AI 服务？"
            }
        }

        var actionTitle: String {
            switch self {
            case .download: "下载并启用"
            case .upload: "发送并处理"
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
    private var pageInputEnabled: Bool { !menuVisible && pageSeek == nil && !scrollHold && !finished && problem == nil }
    private var zoomMotion: Animation? { reduceMotion ? nil : .smooth(duration: 0.28) }
    private var paper: Color { background.color }
    private var visibleImages: [Int: CGImage] { imageVolume == volume.id ? images : store.transitionPages }
    private var readerScheme: ColorScheme {
        let coverVisible = book.mode == .scrolling
            ? volume.page == 0 && visibleLocations.contains(Location(volume: volume.id, page: 0))
            : pages == [0] && visibleImages[0] != nil
        return (coverVisible ? coverBlur.scheme : nil) ?? background.scheme
    }
    private var aiDisplayLocked: Bool { turn != nil || animating || crossing }
    private var aiReady: Bool {
        if book.mode == .scrolling { return visibleLocations.contains(Location(volume: volume.id, page: volume.page)) }
        return loadedKey == readKey && pages.allSatisfy { visibleImages[$0] != nil }
    }
    private var automaticAIKey: String? {
        guard aiReady, pageAI.hasLocalWork else { return nil }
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
              readerPanel == nil, pendingAI == nil, pageSeek == nil, !scrollHold,
              !finished, problem == nil, aiReady, !aiDisplayLocked,
              anchor == nil, queued.isEmpty else { return nil }
        if book.mode == .scrolling {
            guard scrollReady, scrollPhase == .idle else { return nil }
        } else if let target = destination(1) {
            guard ready(target) || prefetchedKey == readKey else { return nil }
        }
        return "\(readKey)-\(autoTurnInterval)"
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                paper.ignoresSafeArea()
                if book.mode == .scrolling {
                    continuous(geo.size)
                        .allowsHitTesting(!menuVisible)
                        .accessibilityHidden(!pageInputEnabled)
                } else {
                    paginated(geo.size)
                        .allowsHitTesting(!menuVisible)
                        .accessibilityHidden(!pageInputEnabled)
                        .task(id: readKey) { await loadPages() }
                }
                Color.black.opacity(1 - ReaderBrightness.clamped(pageSeek?.brightnessPreview ?? brightness))
                    .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
                if let preview = pageSeek?.brightnessPreview {
                    Label(preview.formatted(.percent.precision(.fractionLength(0))),
                          systemImage: preview > 0.5 ? "sun.max.fill" : "sun.min.fill")
                        .miFont(15, .semibold).monospacedDigit()
                        .padding(.horizontal, 18).padding(.vertical, 10)
                        .glassEffect(.regular, in: .capsule)
                        .allowsHitTesting(false)
                        .accessibilityLabel("阅读亮度")
                        .accessibilityValue(preview.formatted(.percent.precision(.fractionLength(0))))
                }
                if menuVisible || pageSeek?.showsProgress == true {
                    readerChrome(geo.size)
                        .allowsHitTesting(menuVisible)
                        .transition(.opacity)
                }
                if let jumpOrigin, jumpOrigin.volume == volume.id,
                   pageSeek == nil, readerPanel == nil, !finished, problem == nil {
                    undoJumpButton(jumpOrigin)
                        .padding(.bottom, 20 + (menuVisible ? 60 * controlScale : 0))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                }
                if let label = store.transitionLabel {
                    Text(label).miFont(13, .medium)
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .glassEffect(.regular, in: .capsule)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .padding(.top, store.controlsVisible ? 34 + 50 * controlScale : 38)
                        .opacity(readerPanel == nil ? 1 : 0)
                        .transition(.opacity)
                        .allowsHitTesting(false)
                        .task(id: label) {
                            try? await Task.sleep(for: .seconds(1.2))
                            guard !Task.isCancelled, store.transitionLabel == label else { return }
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                                store.transitionLabel = nil
                            }
                        }
                }
                if let bookmarkNotice {
                    Label("已添加书签", systemImage: "bookmark.fill")
                        .miFont(13, .medium)
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .glassEffect(.regular, in: .capsule)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .padding(.top, 38)
                        .allowsHitTesting(false)
                        .task(id: bookmarkNotice) {
                            try? await Task.sleep(for: .seconds(1.4))
                            guard !Task.isCancelled, self.bookmarkNotice == bookmarkNotice else { return }
                            self.bookmarkNotice = nil
                        }
                }
                if finished { endCard }
                if let problem {
                    VStack(spacing: 14) {
                        Text(problem).frame(maxWidth: 350)
                        HStack {
                            Button("返回书库") { store.closeReader() }
                            Button("重新定位") {
                                store.closeReader()
                                store.panel = .book(book.id)
                                store.relink(failedVolume ?? volume)
                            }
                            Button("重试") {
                                self.problem = nil
                                if let target = failedVolume { cross(target, forward: target.id == next?.id) }
                                else { retry += 1 }
                            }.buttonStyle(.glassCapsuleProminent)
                        }.buttonStyle(.glassCapsule)
                    }.padding(20).glassEffect(.regular, in: .rect(cornerRadius: 20))
                }
            }
            .onChange(of: geo.size, initial: true) {
                isLandscape = geo.size.width > geo.size.height
                cancelTurn()
                resetZoom()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(paper)
        .ignoresSafeArea(.container, edges: .top)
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
        .onChange(of: store.controlsVisible) { if !store.controlsVisible { readerPanel = nil } }
        .onChange(of: store.panel?.id) { if store.panel != nil { readerPanel = nil } }
        .onAppear { isFullScreen = NSApp.mainWindow?.styleMask.contains(.fullScreen) ?? false }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { _ in isFullScreen = true }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in isFullScreen = false }
        .onChange(of: book.readingDirection) { cancelTurn(); resetZoom() }
        .onChange(of: volume.id) {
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
        .onChange(of: readKey) {
            pendingAI = nil
            pageAI.pageChanged(volume: volume.id, keep: Set(pages + nextAIPages))
        }
        .onChange(of: pageAI.revision) { syncAIImages() }
        .onChange(of: aiDisplayLocked) { syncAIImages() }
        .task(id: automaticAIKey) {
            guard automaticAIKey != nil else { pageAI.automaticWork = nil; return }
            await pageAI.processLocally(volume: volume, pages: pages, nearby: nextAIPages)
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
            }
        }
        .onExitCommand {
            if pageSeek != nil { finishSeek(commit: false) }
            else if readerPanel != nil { dismissPanel() }
            else if store.controlsVisible { toggleControls() }
            else { store.closeReader() }
        }
    }

    private func preparePages(in item: Volume, at page: Int) async throws -> [Int] {
        try await store.prepareCloudFile(item)
        guard layoutMode == .spread else { return [page] }
        // At most four indices cover the current spread and the next one.
        let wide = try await PageCache.shared.landscapePages(item, through: page + 3)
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
                let image = try await PageCache.shared.image(volume, page: page)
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
            let image = try? await PageCache.shared.image(volume, page: page)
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
            _ = try? await PageCache.shared.image(target, page: index)
        }
    }


    // The reading area is the sheet. Only the artwork inside it pans or zooms.
    private func visibleSheet(_ indices: [Int], imageSize: CGSize, window: CGSize,
                              translation: CGSize = .zero, scale: CGFloat = 1) -> some View {
        let origin = ReaderZoom(viewport: window, image: imageSize, rightToLeft: book.rightToLeft).origin
        return sheet(indices, size: imageSize)
            .scaleEffect(scale)
            .offset(x: translation.width + origin.width, y: translation.height + origin.height)
            .frame(width: window.width, height: window.height)
            .background {
                if coverBlur != .off, indices == [0], let artwork = visibleImages[0] {
                    ReaderCoverBackdrop(artwork: artwork, tone: coverBlur)
                } else {
                    paper
                }
            }
            .overlay(alignment: .bottom) {
                if showPageNumbers {
                    let ordered = book.rightToLeft ? Array(indices.reversed()) : indices
                    HStack {
                        if ordered.count == 2 { ReaderPageNumber(index: ordered[0]) }
                        Spacer(minLength: 0)
                        if let last = ordered.last { ReaderPageNumber(index: last) }
                    }
                }
            }
            .clipped()
    }

    private func paginated(_ size: CGSize) -> some View {
        let frame = bounds(for: size)
        return ZStack {
            BookmarkPullFeedback(pull: bookmarkPull)
            if pages.allSatisfy({ visibleImages[$0] != nil }) {
                let current = visibleSheet(pages, imageSize: frame, window: size, translation: pan, scale: zoom)
                if let turn {
                    let target = group(at: turn.destination)
                    let spread = layoutMode == .spread && pages.count == 2 && target.count == 2
                    PageTurn(style: pageAnimation, size: size, progress: progress, side: turn.side,
                             corner: turn.corner, spread: spread, vertical: verticalTurning, page: start) {
                        current
                    } target: {
                        visibleSheet(target, imageSize: bounds(for: size, indices: target), window: size)
                    }
                } else {
                    current.animation(zoomMotion, value: fit)
                        .modifier(BookmarkPullOffset(pull: bookmarkPull))
                }
            } else { ProgressView() }
            PageInput(
                canInteract: { pageInputEnabled },
                down: { point in
                    guard !finished, problem == nil else { return }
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
                swipe: { swipe($0, span: along(size), canPanAlongAxis: along(frame) > along(size) + 1) },
                pullBookmark: { handleBookmarkPull($0, enabled: canPullBookmark(view: size, frame: frame)) }
            )
            .accessibilityElement().accessibilityLabel("\(book.info.title)，第 \(start + 1) 页，共 \(volume.count) 页")
            .accessibilityAction(named: "下一页") { step(1) }
            .accessibilityAction(named: "上一页") { step(-1) }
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

    private func sheet(_ indices: [Int], size: CGSize) -> some View {
        HStack(spacing: 0) {
            ForEach(book.rightToLeft ? Array(indices.reversed()) : indices, id: \.self) { page in
                if let original = visibleImages[page] {
                    let image = aiImages[AIPageLocation(volume: volume.id, page: page)] ?? original
                    let ratios = indices.compactMap { visibleImages[$0] }.map { CGFloat($0.width) / CGFloat($0.height) }
                    let width = size.width * CGFloat(original.width) / CGFloat(original.height) / max(0.01, ratios.reduce(0, +))
                    let left = book.rightToLeft ? indices.last : indices.first
                    let side = indices.count == 2 ? (page == left ? -1 : 1) : 0
                    style.surface(Image(decorative: image, scale: 1), page: page, side: side,
                                  monochromeStrength: monochrome.adjustment)
                        .frame(width: width, height: size.height)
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

    private func beginTurn(side: CGFloat, corner: CGFloat, fromTrackpad: Bool = false) -> Bool {
        guard canAnimate, !animating, !crossing, turn == nil, loadedKey == readKey,
              let target = destination(Int(side) * direction), ready(target) else { return false }
        turn = Turn(destination: target, side: side, corner: corner, fromTrackpad: fromTrackpad)
        return true
    }

    private func drag(_ point: CGPoint, view: CGSize, frame: CGSize) {
        guard let anchor, !animating, !crossing, loadedKey == readKey else { return }
        let delta = CGSize(width: point.x - anchor.x, height: point.y - anchor.y)
        if !panningDrag, bookmarkPull.distance != nil || ReaderBookmarkGesture.starts(delta),
           handleBookmarkPull(.changed(distance: delta.height), enabled: canPullBookmark(view: view, frame: frame)) {
            return
        }
        let movement = along(delta)
        let crossMovement = across(delta)
        let span = along(view)
        let origin = along(CGSize(width: anchor.x, height: anchor.y)) - span / 2
        let edge = abs(origin) >= span * 0.32
        if turn == nil && abs(crossMovement) > 6 && abs(crossMovement) > abs(movement) && across(frame) > across(view) {
            panningDrag = true
        }
        if zoom > 1 || panningDrag || (!edge && along(frame) > span + 1) {
            shift(panStart, by: delta, size: view)
            return
        }
        let side = turn?.side ?? (edge ? (origin > 0 ? 1 : -1) : (movement < 0 ? 1 : -1))
        let distance = -movement * side
        if turn == nil {
            guard ReaderTurnGesture.starts(along: distance, across: crossMovement) else { return }
            let crossOrigin = across(CGSize(width: anchor.x, height: anchor.y))
            let corner = max(-1, min(1, crossOrigin * 2 / max(1, across(view)) - 1))
            guard beginTurn(side: side, corner: corner) else { return }
        }
        if pageAnimation == .curl { progress.curlCrossTravel = crossMovement }
        updateTurn(distance / max(1, span))
    }

    private func release(_ point: CGPoint, speed: CGFloat, view: CGSize, frame: CGSize) {
        guard let anchor else { return }
        self.anchor = nil
        let delta = CGSize(width: point.x - anchor.x, height: point.y - anchor.y)
        let movement = along(delta)
        let span = along(view)
        let origin = along(CGSize(width: anchor.x, height: anchor.y)) - span / 2
        if panningDrag { return }
        if bookmarkPull.distance != nil || ReaderBookmarkGesture.starts(delta),
           handleBookmarkPull(.ended(distance: delta.height), enabled: canPullBookmark(view: view, frame: frame)) {
            return
        }
        if let turn, !animating, !turn.fromTrackpad {
            if pageAnimation == .curl { progress.curlCrossTravel = across(delta) }
            releaseTurn(distance: -movement * turn.side, speed: -speed * turn.side, span: span)
        } else if zoom == 1, along(frame) <= span + 1 || abs(origin) >= span * 0.32,
                  ReaderTurnGesture.starts(along: abs(movement), across: across(delta)) {
            step(movement < 0 ? direction : -direction)
        } else if hypot(delta.width, delta.height) < ReaderTurnGesture.activationDistance {
            if zoom > 1 || abs(origin) < span * 0.16 { toggleControls() }
            else { step((origin < 0 ? -1 : 1) * direction) }
        }
    }

    private func swipe(_ gesture: PageInput.Swipe, span: CGFloat, canPanAlongAxis: Bool) -> Bool {
        switch gesture {
        case let .changed(distance):
            if turn == nil {
                guard !canPanAlongAxis,
                      beginTurn(side: distance < 0 ? 1 : -1, corner: 0, fromTrackpad: true) else { return false }
                store.input()
            }
            guard let turn, turn.fromTrackpad, !animating else { return false }
            updateTurn(-distance * turn.side / max(1, span))
            return true
        case let .ended(distance, speed):
            if let turn, turn.fromTrackpad, !animating {
                releaseTurn(distance: -distance * turn.side, speed: -speed * turn.side, span: span)
            } else {
                guard zoom == 1, !canPanAlongAxis else { return false }
                step(distance < 0 ? direction : -direction)
            }
            return true
        case .cancelled:
            guard turn?.fromTrackpad == true, !animating else { return false }
            settle(commit: false)
            return true
        }
    }

    private func updateTurn(_ fraction: CGFloat) {
        let value = min(0.995, max(0, fraction))
        if progress.value != value { progress.value = value }
    }

    private func releaseTurn(distance: CGFloat, speed: CGFloat, span: CGFloat) {
        let span = max(1, span)
        updateTurn(distance / span)
        settle(commit: ReaderTurnGesture.commits(distance: distance), velocity: speed / span)
    }

    private func step(_ delta: Int) {
        guard problem == nil, !finished, pageSeek == nil else { return }
        store.input()
        if crossing || animating || turn != nil || store.reading != volume.id || (book.mode != .scrolling && loadedKey != readKey) {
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
            turn = Turn(destination: target, side: CGFloat(delta * direction), corner: 0.85)
            animating = true
            let token = generation
            Task { @MainActor in
                // Present the unturned sheet once before interpolating the shader.
                try? await Task.sleep(for: .milliseconds(17))
                if token == generation { settle(commit: true) }
            }
        } else { jump(target) }
    }

    private func settle(commit: Bool, velocity: CGFloat = 0) {
        guard let turn else { return }
        animating = true
        let token = generation
        let end: CGFloat = commit ? 1 : 0
        let remaining = abs(end - progress.value)
        let fullDuration: CGFloat = pageAnimation == .curl ? 0.34 : 0.23
        let towardEnd = max(0, commit ? velocity : -velocity)
        let duration = min(queued.isEmpty ? fullDuration : 0.105,
                           max(0.09, fullDuration * sqrt(remaining) / (1 + towardEnd * 0.14)))
        let startSlope = min(0.65, 0.2 * towardEnd * duration / max(0.01, remaining))
        withAnimation(.timingCurve(0.2, startSlope, 0.32, 1, duration: duration), completionCriteria: .removed) {
            progress.value = end
        } completion: {
            guard token == generation else { return }
            self.turn = nil
            self.progress = PageTurnProgress()
            animating = false
            if commit { jump(turn.destination) } else { dequeue() }
        }
    }

    private func dequeue() {
        guard !queued.isEmpty, turn == nil, !animating, !crossing, store.reading == volume.id else { return }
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
        bookmarkPull.distance = nil
        crossingTask?.cancel()
        crossing = false
        generation += 1
        turn = nil
        progress = PageTurnProgress()
        anchor = nil
        animating = false
        queued.removeAll()
        pageSeek = nil
    }

    @discardableResult
    private func beginSeek(_ source: PageSeek.Source, origin: CGPoint = .zero) -> Bool {
        guard pageSeek == nil, store.active, readerPanel == nil, problem == nil, !finished, !crossing,
              source == .slider ? volume.count > 1 : (!store.controlsVisible &&
                  (gestures.holdToAdjustBrightness || (gestures.holdToSeek && volume.count > 1))) else { return false }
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
            case .progress where gestures.holdToSeek && volume.count > 1: seek.axis = .progress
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
        .glassEffect(.regular, in: .capsule)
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
                    prepared[index] = try await PageCache.shared.image(target, page: index)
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
        if pageSeek != nil && key == 53 { finishSeek(commit: false); return true }
        if readerPanel != nil {
            if key == 53 { dismissPanel(); return true }
            return false
        }
        if key == 53 {
            if store.controlsVisible { toggleControls() } else { store.closeReader() }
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
        store.input()
        readerPanel = panel
        if panel != nil { pageSeek = nil }
    }

    private func syncAIImages() {
        if !aiDisplayLocked { aiImages = pageAI.displayed }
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
        let panelHeight = max(200, size.height - height - 50)
        let panelScale = min(controlScale, max(1, panelHeight / 400))
        return ZStack(alignment: .top) {
            if menuVisible {
                Color.clear.contentShape(Rectangle())
                    .onTapGesture {
                        guard pageSeek == nil else { return }
                        if readerPanel != nil { show(nil) } else { toggleControls() }
                    }
                    .accessibilityHidden(true)
            }
            if let panel = readerPanel {
                let side: Alignment = panel == .volumes ? .topLeading : .topTrailing
                readerPanelBody(panel, maxHeight: panelHeight / panelScale)
                    .readerTypography(layoutScale: panelScale)
                    .scaleEffect(panelScale, anchor: panel == .volumes ? .topLeading : .topTrailing)
                    .frame(width: width, alignment: side)
                    .padding(.top, height + 32)
            }
            VStack {
                if menuVisible && (pageSeek == nil || pageSeek?.source == .slider) {
                    toolbar(size)
                        .frame(width: width / controlScale, height: 52)
                        .glassEffect(.regular, in: .capsule)
                        .scaleEffect(controlScale, anchor: .top)
                }
                Spacer(minLength: 0)
                if readerPanel == nil {
                    controls.scaleEffect(controlScale, anchor: .bottom)
                }
            }
            .readerTypography(layoutScale: controlScale)
            .padding(.vertical, 20)
        }
        .frame(width: size.width, height: size.height, alignment: .top)
    }

    private func toolbar(_ size: CGSize) -> some View {
        let marked = volume.marks.contains(start)
        let expanded = readerPanel?.isSettings == true
        return HStack(spacing: 3) {
            ReaderButton(icon: "chevron.backward", title: "返回") { store.closeReader() }
            Button {
                show(nil)
                store.panel = .book(book.id)
            } label: {
                BookTitle(info: book.info, size: 14, maxLogoWidth: 68, weight: .semibold)
                    .padding(.horizontal, 8).frame(height: 36)
                    .contentShape(Capsule())
            }
            .buttonStyle(ReaderPressStyle())
            .accessibilityHint("打开书籍信息")
            .help("书籍信息")
            Button {
                show(readerPanel == .volumes ? nil : .volumes)
            } label: {
                HStack(spacing: 7) {
                    Text(book.label(volume)).miFont(12, .medium).fixedSize()
                        .foregroundStyle(readerPanel == .volumes ? Color.white : .secondary)
                    Image(systemName: readerPanel == .volumes ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 8).frame(height: 36)
                .foregroundStyle(readerPanel == .volumes ? Color.white : .primary)
                .background(readerPanel == .volumes ? Color.boom : .clear, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(ReaderPressStyle())
            .accessibilityAddTraits(readerPanel == .volumes ? .isSelected : [])
            .accessibilityHint(readerPanel == .volumes ? "关闭分卷目录" : "打开分卷目录")
            .help("分卷目录")
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                ReaderButton(icon: "minus.magnifyingglass", title: "缩小") { setZoom(magnification * 0.8, in: size) }
                    .disabled(magnification <= 1)
                Button {
                    setZoom(1, in: size, reset: true)
                } label: {
                    ReaderZoomLabel(scale: magnification)
                        .miFont(12, .medium).monospacedDigit().fixedSize()
                        .frame(minWidth: 40, minHeight: 34).contentShape(Capsule())
                }.buttonStyle(ReaderPressStyle()).help("还原缩放")
                ReaderButton(icon: "plus.magnifyingglass", title: "放大") { setZoom(magnification * 1.25, in: size) }
                    .disabled(magnification >= maximumZoom)
            }.fixedSize()
            Divider().frame(height: 20).padding(.horizontal, 5)
            ReaderButton(icon: marked ? "bookmark.fill" : "bookmark", title: marked ? "移除书签" : "添加书签", selected: marked) {
                store.setBookmark(!marked, volume: volume.id, page: start)
            }
            ReaderButton(icon: readerPanel == .pages ? "square.grid.2x2.fill" : "square.grid.2x2",
                         title: "缩略图与书签", selected: readerPanel == .pages) {
                show(readerPanel == .pages ? nil : .pages)
            }
            ReaderButton(icon: "sparkles", title: "AI 增强", selected: readerPanel == .ai) {
                show(readerPanel == .ai ? nil : .ai)
            }
            ReaderButton(icon: "slider.horizontal.3", title: "阅读设置", selected: expanded) {
                show(expanded ? nil : .options)
            }
            ReaderButton(icon: isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                         title: isFullScreen ? "退出全屏" : "进入全屏") {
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
        case .options: book.mode == .scrolling ? 550 : 700
        case .paper: layoutMode == .spread ? 516 : 386
        case .ai: 478
        }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                if panel == .paper {
                    ReaderButton(icon: "chevron.backward", title: "返回阅读设置") { show(.options) }
                }
                Text(panel.rawValue).miFont(16, .semibold)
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
                PagePicker(volume: volume, visiblePages: pages) { index in
                    show(nil)
                    jumpWithUndo(index)
                }
            case .ai:
                ReaderAIPanel(state: pageAI, canProcess: aiReady,
                              hasPreview: pageAI.hasPreview(volume: volume.id, pages: pages),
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
                        }), fit: $fit, background: $background, brightness: $brightness,
                                      showPageNumbers: $showPageNumbers, coverBlur: $coverBlur,
                                      autoTurnEnabled: $autoTurnEnabled,
                                      autoTurnSeconds: Binding(get: { autoTurnInterval }, set: { value in
                            let range = ReaderOptions.autoTurnRange
                            storedAutoTurnSeconds = min(range.upperBound, max(range.lowerBound, value))
                        })) { show(.paper) }
                    }
                }
                .scrollIndicators(panel == .options ? .never : .automatic)
                .scrollBounceBehavior(.basedOnSize)
                .id(panel)
            }
        }
        .padding(.horizontal, 18).padding(.top, 10).padding(.bottom, 18)
        .frame(width: panel.width, height: min(maxHeight, preferredHeight), alignment: .top)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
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
        return HStack(spacing: 14) {
            Button { step(-order) } label: {
                Image(systemName: vertical ? (order == direction ? "chevron.up" : "chevron.down") : "chevron.left")
                    .frame(width: 30, height: 30)
            }.accessibilityLabel(order == 1 ? "上一页" : "下一页")
            ReaderProgressSlider(volume: volume, page: start, target: pageSeek?.target, rightToLeft: book.rightToLeft,
                                 select: selectProgress, edit: editProgress)
            Text("\((pageSeek?.target ?? start) + 1) / \(volume.count)").miFont(13).monospacedDigit().fixedSize()
            Button { step(order) } label: {
                Image(systemName: vertical ? (order == direction ? "chevron.down" : "chevron.up") : "chevron.right")
                    .frame(width: 30, height: 30)
            }.accessibilityLabel(order == 1 ? "下一页" : "上一页")
        }
        .font(.system(size: 15, weight: .medium))
        .buttonStyle(.plain).padding(.horizontal, 12).frame(maxWidth: 460, minHeight: 48)
        .glassEffect(.regular, in: .capsule)
    }

    private var endCard: some View {
        VStack(spacing: 15) {
            Text("已读完\(book.label(volume))").miFont(18, .semibold)
            HStack {
                Button("返回末页") { finished = false; store.input() }
                Button("关闭阅读器") { store.closeReader() }
            }.buttonStyle(.glassCapsule)
        }.padding(26).glassEffect(.regular, in: .rect(cornerRadius: 22))
    }

    private func continuous(_ size: CGSize) -> some View {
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
                        .frame(width: size.width * displayedScrollZoom)
                        .overlay(alignment: .bottomTrailing) {
                            if showPageNumbers && visibleLocations.contains(location) { ReaderPageNumber(index: index) }
                        }
                        .onDisappear { visibleLocations.remove(location) }
                        .id(location)
                    }
                }
                Button("读完本书") { complete() }
                    .buttonStyle(.glassCapsuleProminent).padding(.vertical, 75)
            }.scrollTargetLayout()
        }
        .scrollDisabled(menuVisible || scrollHold || pageSeek != nil)
        .scrollPosition($scrollPosition, anchor: .top)
        .background {
            ScrollZoomFrames(scale: scrollZoom) { scale in
                let offset = scrollPosition.point ?? scrollOffset
                let next = ReaderZoom.scrollOffset(offset, from: displayedScrollZoom, to: scale, around: scrollFocus)
                displayedScrollZoom = scale
                scrollPosition.scrollTo(point: next)
            }
        }
        .onScrollGeometryChange(for: CGPoint.self) { $0.contentOffset } action: { _, offset in
            scrollOffset = offset
        }
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            max(0, -(geometry.contentOffset.y + geometry.contentInsets.top))
        } action: { _, distance in
            guard scrollPhase == .interacting, scrollZoom == 1, pageInputEnabled else { return }
            bookmarkPull.distance = distance > 0 ? distance : nil
        }
        .overlay { BookmarkPullFeedback(pull: bookmarkPull) }
        .onAppear {
            scrollPosition.scrollTo(id: Location(volume: volume.id, page: volume.page), anchor: .top)
            scrollReady = true
        }
        .onChange(of: scrollTo) { updatePosition() }
        .onChange(of: readKey) { dequeue() }
        .onScrollPhaseChange { oldPhase, phase, context in
            if oldPhase == .interacting && phase != .interacting && bookmarkPull.distance != nil {
                let geometry = context.geometry
                let distance = -(geometry.contentOffset.y + geometry.contentInsets.top)
                finishBookmarkPull(commit: scrollZoom == 1 && ReaderBookmarkGesture.commits(distance))
            }
            scrollPhase = phase
            store.input()
        }
        .simultaneousGesture(TapGesture().onEnded { toggleControls() }, isEnabled: !gestures.doubleTapZoom)
        .simultaneousGesture(SpatialTapGesture(count: 2).exclusively(before: TapGesture()).onEnded { result in
            switch result {
            case .first(let tap): toggleDoubleTapZoom(at: tap.location, in: size)
            case .second: toggleControls()
            }
        }, isEnabled: gestures.doubleTapZoom)
        .highPriorityGesture(scrollSeekGesture(size: size), isEnabled: gestures.holdDragEnabled && !menuVisible)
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

    private func toggleControls() {
        guard pageSeek == nil, !scrollHold else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
            store.controlsVisible.toggle()
        }
        store.input()
    }

    private func addBookmark() {
        guard pageInputEnabled, aiReady, !animating, !crossing, turn == nil,
              store.reading == volume.id, store.setBookmark(true, volume: volume.id, page: start) else { return }
        store.input()
        bookmarkNotice = Date()
    }

    private func canPullBookmark(view: CGSize, frame: CGSize) -> Bool {
        pageInputEnabled && aiReady && !verticalTurning && !animating && !crossing &&
            turn == nil && zoom == 1 && frame.height <= view.height + 1
    }

    private func handleBookmarkPull(_ gesture: PageInput.BookmarkPull, enabled: Bool) -> Bool {
        switch gesture {
        case let .changed(distance):
            guard enabled else { return false }
            bookmarkPull.distance = max(0, distance)
        case let .ended(distance):
            guard enabled || bookmarkPull.distance != nil else { return false }
            finishBookmarkPull(commit: enabled && ReaderBookmarkGesture.commits(distance))
        case .cancelled:
            finishBookmarkPull(commit: false)
        }
        return true
    }

    private func finishBookmarkPull(commit: Bool) {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.24)) {
            bookmarkPull.distance = nil
        }
        if commit { addBookmark() }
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
        guard pageSeek == nil, !scrollHold, scrollReady, let location = scrollTo, visibleLocations.contains(location),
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
}

@Observable private final class BookmarkPullState {
    var distance: CGFloat?
}

private struct BookmarkPullOffset: ViewModifier {
    let pull: BookmarkPullState

    func body(content: Content) -> some View {
        content.offset(y: ReaderBookmarkGesture.offset(pull.distance ?? 0))
    }
}

private struct BookmarkPullFeedback: View {
    let pull: BookmarkPullState

    var body: some View {
        let distance = pull.distance ?? 0
        let ready = ReaderBookmarkGesture.commits(distance)
        Label(ready ? "松手添加书签" : "下拉添加书签", systemImage: ready ? "bookmark.fill" : "bookmark")
            .miFont(13, .medium)
            .foregroundStyle(ready ? Color.boom : .secondary)
            .frame(height: ReaderBookmarkGesture.pullDistance)
            .opacity(min(1, distance / ReaderBookmarkGesture.pullDistance))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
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

private struct ReaderPageNumber: View {
    let index: Int

    var body: some View {
        Text((index + 1).formatted())
            .miFont(12, .semibold).monospacedDigit()
            .foregroundStyle(.white)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(.black.opacity(0.62), in: Capsule())
            .padding(12)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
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
                            .background { ReaderCoverBackdrop(artwork: artwork, tone: coverBlur) }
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
                let page = try await PageCache.shared.image(volume, page: index, pixels: pixels)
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
    let volume: Volume
    let visiblePages: [Int]
    let choose: (Int) -> Void
    @State private var bookmarks = false

    var body: some View {
        VStack {
            ReaderSegments(label: "目录", selection: $bookmarks,
                           options: [(false, "全部页面"), (true, "书签 · \(volume.marks.count)")])
                .fixedSize(horizontal: false, vertical: true)
            ScrollViewReader { proxy in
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
    }
}

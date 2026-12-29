import SwiftUI
import UniformTypeIdentifiers

enum Panel: Identifiable {
    case onboarding, settings, groups, history(String?), book(UUID), edit(UUID), importing(ImportBatch), cloudImport(UUID?)
    case localTransfer, privateSelection
    var id: String {
        switch self {
        case .onboarding: "onboarding"
        case .settings: "settings"
        case .cloudImport: "cloudImport"
        case .localTransfer: "localTransfer"
        case .privateSelection: "privateSelection"
        case .groups: "groups"
        case .history(let key): "history" + (key ?? "")
        case .book(let id): "book" + id.uuidString
        case .edit(let id): "edit" + id.uuidString
        case .importing(let batch): batch.id.uuidString
        }
    }

    var isOnboarding: Bool {
        if case .onboarding = self { return true }
        return false
    }
}

enum SectionTab: String, CaseIterable {
    case home = "首页", books = "书库", search = "搜索"
}

@MainActor @Observable
final class Library {
    #if DEBUG
    static let shared = ProcessInfo.processInfo.environment["BOOM_TEST_LIBRARY"].map { Library(root: URL(fileURLWithPath: $0)) } ?? Library()
    #else
    static let shared = Library()
    #endif
    private(set) var shelf = Shelf()
    private(set) var shelfSync: ShelfSync?
    var privateScreen = false
    var privateWorking = false
    @ObservationIgnored var cancelPrivateWork: (() -> Void)?
    var privateLockRevision = 0
    var privateLibrary: Library?
    let privateSession: PrivateSession?
    let pageCache: PageCache
    var isPrivate: Bool { privateSession != nil }

    var tab: SectionTab {
        didSet { UserDefaults.standard.set(tab.rawValue, forKey: "section") }
    }
    var panel: Panel? {
        didSet {
            if case let .importing(batch) = oldValue, panel?.id != batch.id.uuidString {
                discardUnimportedTransfers(batch.receivedFiles)
            }
        }
    }
    var message: String?
    var busy = false
    var group: String?
    var query = ""
    var reading: UUID?
    var transitionPages = [Int: CGImage]()
    var transitionLabel: String?
    var controlsVisible = true
    var focusSearch = 0
    var active = true
    let directory: URL
    var cloudSettings = CloudSettings()
    var cloudStatus: String?
    var cloudCoverRevision = 0
    private(set) var metadataProgress: (finished: Int, total: Int)?
    private(set) var metadataStatus: String?
    var syncing = false
    var lastSyncAttempt = Date.distantPast
    var syncTask: Task<Void, Never>?
    var busyLabel = "正在读取漫画"
    var cloudTask: Task<Void, Never>?
    var cloudDownloads = [URL: Task<Void, Error>]()
    private let index: URL
    private var importTask: Task<Void, Never>?
    private var timerStart: Date?
    private var lastInput = Date()
    private var newSession = true
    private var opened = false
    private var loadFailed = false
    @ObservationIgnored private var shelfBeforeReadingProgress: Shelf?

    init(root: URL = URL.applicationSupportDirectory.appending(path: "BOOM", directoryHint: .isDirectory)) {
        privateSession = nil
        pageCache = .shared
        directory = root
        index = root.appending(path: "Library.json")
        tab = Preferences.initialTab
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            loadCloudSettings()
            if FileManager.default.fileExists(atPath: index.path) {
                let data = try Data(contentsOf: index)
                shelf = try JSONDecoder().decode(Shelf.self, from: data)
                shelfSync = try JSONDecoder().decode(SavedSync.self, from: data).sync
            }
        } catch {
            loadFailed = true
            message = "书库读取失败，已暂停写入。\n\(error.localizedDescription)"
        }
    }

    init(session: PrivateSession, directory: URL) throws {
        privateSession = session
        pageCache = PageCache(session: session)
        self.directory = directory
        index = directory.appending(path: "index.sealed")
        tab = .books
        shelf = try session.load()
        try session.removeUnreferenced(in: shelf)
    }

    private struct SavedSync: Codable { let sync: ShelfSync? }

    private struct SavedShelf: Encodable {
        let shelf: Shelf
        let sync: ShelfSync?

        func encode(to encoder: Encoder) throws {
            try shelf.encode(to: encoder)
            try SavedSync(sync: sync).encode(to: encoder)
        }
    }

    @discardableResult func save(_ change: (inout Shelf) -> Void = { _ in }) -> Bool {
        var updated = shelf
        change(&updated)
        var sync = shelfSync
        if shelfBeforeReadingProgress == nil { sync?.record(previous: shelf, current: updated) }
        return persist(updated, sync: sync)
    }

    @discardableResult func persist(_ updated: Shelf, sync: ShelfSync?) -> Bool {
        guard !loadFailed else { message = "请检查书库文件 \(index.path)"; return false }
        var sync = sync
        if let previous = shelfBeforeReadingProgress { sync?.record(previous: previous, current: updated) }
        do {
            if let privateSession { try privateSession.save(updated) }
            else { try JSONEncoder().encode(SavedShelf(shelf: updated, sync: sync)).write(to: index, options: .atomic) }
            shelf = updated
            shelfSync = sync
            shelfBeforeReadingProgress = nil
            return true
        } catch {
            message = "无法保存书库。\(error.localizedDescription)"
            return false
        }
    }

    func edit(_ book: Book) {
        guard let i = shelf.books.firstIndex(where: { $0.id == book.id }), !book.volumes.isEmpty else { return }
        save { $0.books[i] = book }
    }

    @discardableResult func setBookmark(_ marked: Bool, volume: UUID, page: Int) -> Bool {
        guard let location = shelf.locate(volume) else { return false }
        let item = shelf.books[location.book].volumes[location.volume]
        guard (0..<item.count).contains(page) else { return false }
        guard item.marks.contains(page) != marked else { return true }
        return save { data in
            if marked { data.books[location.book].volumes[location.volume].marks.insert(page) }
            else { data.books[location.book].volumes[location.volume].marks.remove(page) }
        }
    }

    func saveThought(_ text: String, volume: UUID, page: Int) -> Bool {
        guard let location = shelf.locate(volume),
              (0..<shelf.books[location.book].volumes[location.volume].count).contains(page) else { return false }
        return save { $0.setThought(text, volume: volume, page: page) }
    }

    func cover(_ id: UUID) -> URL { directory.appending(path: id.uuidString + ".jpg") }

    func aiPreloadDirectory(for id: UUID) -> URL {
        directory.appending(path: "AI Preloads").appending(path: id.uuidString)
    }

    func refreshBookMetadata() {
        let books = shelf.books.filter { !$0.volumes.isEmpty }
        guard metadataProgress == nil, !books.isEmpty, !loadFailed else { return }
        metadataStatus = nil
        metadataProgress = (0, books.count)
        Task {
            var updated = 0
            var failed = 0
            var finished = 0
            var pending = books.makeIterator()
            await withTaskGroup(of: (Book, Result<BookMatch.Refresh?, Error>).self) { group in
                func enqueue(_ book: Book, coverURL: URL) {
                    group.addTask {
                        let cached = book.info.coverURL.flatMap { _ in try? Data(contentsOf: coverURL) }
                        let needsCover = cached.map(BookMatch.isHighResolutionCover) != true
                        do { return (book, .success(try await BookMatch.refresh(book, needsCover: needsCover))) }
                        catch { return (book, .failure(error)) }
                    }
                }
                for _ in 0..<3 {
                    if let book = pending.next() { enqueue(book, coverURL: cover(book.id)) }
                }
                for await (book, result) in group {
                    do {
                        if let refresh = try result.get(), try applyMetadataRefresh(refresh, to: book) { updated += 1 }
                    } catch { failed += 1 }
                    finished += 1
                    metadataProgress = (finished, books.count)
                    if let next = pending.next() { enqueue(next, coverURL: cover(next.id)) }
                }
            }
            let count = "已更新 \(updated) / \(books.count) 部"
            metadataStatus = failed == 0 ? count : count + " · \(failed) 部失败"
            metadataProgress = nil
        }
    }

    private func applyMetadataRefresh(_ result: BookMatch.Refresh, to snapshot: Book) throws -> Bool {
        guard let index = shelf.books.firstIndex(where: { $0.id == snapshot.id }),
              shelf.books[index].info == snapshot.info,
              result.info != snapshot.info || result.cover != nil else { return false }
        if case .edit(snapshot.id) = panel { return false }
        let destination = cover(snapshot.id)
        let previousCover: Data?
        if let bytes = result.cover {
            previousCover = FileManager.default.fileExists(atPath: destination.path) ? try Data(contentsOf: destination) : nil
            try bytes.write(to: destination, options: .atomic)
        } else {
            previousCover = nil
        }
        guard save({ $0.books[index].info = result.info }) else {
            if result.cover != nil {
                if let previousCover { try previousCover.write(to: destination, options: .atomic) }
                else { try FileManager.default.removeItem(at: destination) }
            }
            throw ReadingIssue("无法保存漫画资料。")
        }
        if result.cover != nil { cloudCoverRevision += 1 }
        return true
    }

    func choose(addingTo: UUID? = nil) {
        let picker = NSOpenPanel()
        picker.directoryURL = libraryFolder
        picker.prompt = "导入"
        picker.canChooseDirectories = true
        picker.allowsMultipleSelection = true
        picker.allowedContentTypes = [.folder, .image] + ComicSource.formats.compactMap { UTType(filenameExtension: $0) }
        picker.begin { [weak self] response in
            if response == .OK { self?.scan(picker.urls, addingTo: addingTo) }
        }
    }

    var libraryFolder: URL? {
        UserDefaults.standard.string(forKey: "libraryFolder").map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    func prepareLibrary() {
        guard !busy, !loadFailed else { return }
        do { try finishPrivateCleanup() } catch { message = error.localizedDescription; return }
        #if DEBUG
        guard ProcessInfo.processInfo.environment["BOOM_TEST_LIBRARY"] == nil else { return }
        #endif
        if let libraryFolder {
            importLibraryFolder(libraryFolder)
            return
        }
        guard shelf.books.isEmpty, panel == nil, reading == nil,
              !UserDefaults.standard.bool(forKey: "librarySetupCompleted") else { return }
        panel = .onboarding
    }

    func finishOnboarding() {
        guard panel?.isOnboarding == true else { return }
        UserDefaults.standard.set(true, forKey: "librarySetupCompleted")
        panel = nil
    }

    func chooseLibraryFolder() {
        guard !busy, !loadFailed else { return }
        let picker = NSOpenPanel()
        picker.prompt = "设为书库文件夹"
        picker.directoryURL = libraryFolder
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.begin { [weak self] response in
            guard let self, response == .OK, let folder = picker.url, !self.busy else { return }
            UserDefaults.standard.set(folder.path, forKey: "libraryFolder")
            self.finishOnboarding()
            self.importLibraryFolder(folder)
        }
    }

    private func importLibraryFolder(_ folder: URL) {
        guard !busy, !loadFailed else { return }
        #if DEBUG
        guard ProcessInfo.processInfo.environment["BOOM_TEST_LIBRARY"] == nil else { return }
        #endif
        let existing = Set(shelf.books.flatMap { $0.volumes }.map { $0.url })
        busy = true
        let excluded = shelf.privateSourceIDs ?? []
        let worker = Task.detached(priority: .utility) {
            ImportBatch.scan([folder], existing: existing, excluded: excluded)
        }
        importTask = Task {
            let batch = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled else { return }
            busy = false
            commit(batch, plan: .folders, title: "", destination: nil, automatically: true)
        }
    }

    func scan(_ urls: [URL], addingTo: UUID? = nil, fromFinder: Bool = false, receivedLocally: Bool = false) {
        guard !urls.isEmpty, !busy, !privateScreen else { return }
        let all = shelf.books.flatMap(\.volumes)
        if fromFinder, urls.count == 1, let existing = all.first(where: { $0.url == urls[0].standardizedFileURL.resolvingSymlinksInPath() }) {
            open(existing)
            return
        }
        if reading != nil { closeReader() }
        // Keep the guide in place if the user cancels the scan or nothing can be imported.
        if panel?.isOnboarding != true { panel = nil }
        busy = true
        let paths = Set(all.map(\.url))
        let worker = Task.detached(priority: .userInitiated) { ImportBatch.scan(urls, existing: paths) }
        importTask = Task {
            var batch = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled else {
                if receivedLocally { discardUnimportedTransfers(urls) }
                return
            }
            busy = false
            if panel?.isOnboarding == true {
                guard !batch.items.isEmpty else {
                    message = batch.warnings.prefix(3).joined(separator: "\n")
                    return
                }
                finishOnboarding()
            }
            batch.openAfterImport = fromFinder && batch.items.count == 1
            batch.appendTo = addingTo
            if receivedLocally { batch.receivedFiles = urls }
            if batch.items.count == 1 && batch.warnings.isEmpty && addingTo == nil && !receivedLocally {
                commit(batch, plan: .individual, title: "", destination: nil)
            } else { panel = .importing(batch) }
        }
    }

    private func discardUnimportedTransfers(_ files: [URL]) {
        guard !files.isEmpty else { return }
        let kept = Set(shelf.books.flatMap(\.volumes).map { $0.url.standardizedFileURL.resolvingSymlinksInPath() })
        for file in files where !kept.contains(file.standardizedFileURL.resolvingSymlinksInPath()) {
            try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
        }
    }

    func cancelScan() {
        importTask?.cancel()
        cloudTask?.cancel()
        cloudTask = nil
        busyLabel = "正在读取漫画"
        busy = false
    }

    enum Plan: String, CaseIterable {
        case individual = "分别入库", combined = "合为一本", folders = "按文件夹", append = "追加到已有书籍"
    }

    func commit(_ batch: ImportBatch, plan: Plan, title: String, destination: UUID?, automatically: Bool = false) {
        var selected = batch.items.filter(\.selected)
        let separate = UserDefaults.standard.object(forKey: "defaultSeparateCover") as? Bool ?? true
        for index in selected.indices { selected[index].volume.separateCover = separate }
        guard let first = selected.first else { return }
        let groups: [[Candidate]]
        switch plan {
        case .folders:
            var seen = Set<String>()
            let grouped = Dictionary(grouping: selected, by: \.group)
            groups = selected.compactMap { seen.insert($0.group).inserted ? grouped[$0.group] : nil }
        case .individual: groups = selected.map { [$0] }
        default: groups = [selected]
        }
        do {
            for item in selected { try item.cover.write(to: cover(item.id), options: .atomic) }
        } catch { message = error.localizedDescription; return }
        var created: UUID?
        save { data in
            if plan == .append, let index = data.books.firstIndex(where: { $0.id == destination }) {
                data.books[index].volumes += selected.map(\.volume)
                created = destination
                return
            }
            for items in groups {
                let head = items[0]
                var info = head.volume.info
                switch plan {
                case .combined: info.title = title.isEmpty ? head.title : title
                case .folders: info.title = head.group
                default: info.title = head.title
                }
                var book = Book(info: info, volumes: items.map(\.volume))
                Preferences.applyDefaults(to: &book, fileRTL: head.rtl)
                if !automatically, let group { book.groups.insert(group) }
                data.books.append(book)
                created = book.id
            }
        }
        guard !automatically, shelf.locate(first.id) != nil else { return }
        panel = nil
        tab = .books
        if batch.openAfterImport { open(first.volume) }
        else if groups.count == 1, let created { panel = .book(created) }
    }

    func relink(_ old: Volume) {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.prompt = "重新定位"
        picker.begin { [weak self] result in
            guard let self, result == .OK, let url = picker.url else { return }
            Task {
                do {
                    let item = try await Task.detached { try Candidate(url.standardizedFileURL.resolvingSymlinksInPath(), group: "") }.value
                    await PageCache.shared.reset()
                    guard let location = self.shelf.locate(old.id) else { return }
                    let current = self.shelf.books[location.book].volumes[location.volume]
                    guard current.url == old.url, current.cloud == old.cloud else { return }
                    guard !self.shelf.books.flatMap(\.volumes).contains(where: { $0.id != old.id && $0.url == item.volume.url }) else {
                        throw ReadingIssue("新位置已由另一卷使用。")
                    }
                    var updated = current
                    updated.url = item.volume.url
                    updated.cloud = nil
                    updated.count = item.volume.count
                    updated.page = min(current.page, updated.count - 1)
                    updated.marks = current.marks.filter { $0 < updated.count }
                    let destination = self.cover(old.id)
                    let files = FileManager.default
                    let previous = files.fileExists(atPath: destination.path) ? try Data(contentsOf: destination) : nil
                    try item.cover.write(to: destination, options: .atomic)
                    if self.save({ $0.books[location.book].volumes[location.volume] = updated }) {
                        self.cloudCoverRevision &+= 1
                    } else if let previous {
                        try previous.write(to: destination, options: .atomic)
                    } else {
                        try files.removeItem(at: destination)
                    }
                } catch { self.message = error.localizedDescription }
            }
        }
    }

    func open(_ volume: Volume, at page: Int? = nil) {
        closeReader()
        panel = nil
        guard let location = shelf.locate(volume.id) else { return }
        if let page { shelf.books[location.book].volumes[location.volume].page = max(0, min(volume.count - 1, page)) }
        controlsVisible = !UserDefaults.standard.bool(forKey: "hideReaderControls")
        reading = volume.id
        lastInput = Date()
    }

    func crossVolume(_ target: Volume, page: Int, label: String, prepared: [Int: CGImage], forward: Bool) {
        let keepControls = controlsVisible
        if forward { finish() }
        open(target, at: page)
        controlsVisible = keepControls
        transitionPages = prepared
        transitionLabel = label
    }

    func didDisplay() {
        guard !opened, let reading, let location = shelf.locate(reading) else { return }
        opened = true
        newSession = true
        input()
        save { $0.books[location.book].volumes[location.volume].lastRead = Date() }
    }

    func input() {
        guard opened else { return }
        let now = Date()
        if now.timeIntervalSince(lastInput) > Preferences.idleInterval { tick() }
        lastInput = now
        if active && timerStart == nil { timerStart = now }
    }

    func tick(pause: Bool = false, finished: Bool = false) {
        defer {
            if shelfBeforeReadingProgress != nil { persist(shelf, sync: shelfSync) }
        }
        guard let reading, opened, shelf.locate(reading) != nil else { return }
        let now = Date()
        let until = min(now, lastInput.addingTimeInterval(Preferences.idleInterval))
        if let start = timerStart, until >= start {
            trackReadingProgress()
            shelf.log(reading, from: start, to: until, newSession: newSession, finished: finished)
            newSession = false
            timerStart = until
        }
        if pause || until < now {
            timerStart = nil
            newSession = true
        }
    }

    func land(_ page: Int) {
        guard let reading, let location = shelf.locate(reading) else { return }
        input()
        var volume = shelf.books[location.book].volumes[location.volume]
        let destination = min(max(0, page), volume.count - 1)
        guard destination != volume.page || volume.completed else { return }
        trackReadingProgress()
        volume.page = destination
        volume.lastRead = Date()
        volume.completed = false
        shelf.books[location.book].volumes[location.volume] = volume
    }

    private func trackReadingProgress() {
        if shelfBeforeReadingProgress == nil { shelfBeforeReadingProgress = shelf }
    }

    func finish() {
        guard opened, let reading, let location = shelf.locate(reading) else { return }
        input()
        tick(pause: true, finished: true)
        save { $0.books[location.book].volumes[location.volume].completed = true }
    }

    func closeReader() {
        let wasReading = reading != nil
        tick(pause: true)
        opened = false
        controlsVisible = true
        transitionLabel = nil
        transitionPages = [:]
        reading = nil
        if wasReading, shelfSync?.pending != nil { requestSync() }
    }

    func endPrivateSession() {
        closeReader()
        privateSession?.revoke()
        shelf = Shelf()
        shelfBeforeReadingProgress = nil
        message = nil
    }

    func recordSearch() {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty, !UserDefaults.standard.bool(forKey: "disableSearchHistory") else { return }
        save { data in
            data.searches.removeAll { $0 == term }
            data.searches.insert(term, at: 0)
            data.searches = Array(data.searches.prefix(12))
        }
    }
}

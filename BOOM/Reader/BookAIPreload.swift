import SwiftUI

struct BookAIPlan {
    enum Mode: String, CaseIterable {
        case enhance = "画质增强", colorize = "AI 上色", both = "增强并上色"

        var operations: [PageAIOperation] {
            switch self {
            case .enhance: [.enhance]
            case .colorize: [.colorize]
            case .both: [.enhance, .colorize]
            }
        }
    }

    let requests: [PageAIRequest]
    var key: String { PageAIEngine.preloadKey(for: requests) }

    var downloads: [(PageAIOperation, Int)] {
        requests.compactMap { request in
            guard request.provider == .local,
                  let bytes = PageAIEngine.modelDownloadSizeIfNeeded(for: request.operation, enhancer: request.enhancer) else { return nil }
            return (request.operation, bytes)
        }
    }

    func remoteServices() throws -> [String] {
        try requests.compactMap { request in
            switch request.provider {
            case .local: return nil
            case .replicate:
                if try request.readKey() == nil { throw PageAIError("请先在 AI 面板配置 Replicate API Key。") }
                return "Replicate"
            case .custom:
                return try request.endpoint().host ?? request.provider.title
            }
        }
    }
}

struct BookAIResults: Sendable {
    let directory: URL

    var selectedPlan: String? {
        guard let key = try? String(contentsOf: directory.appending(path: "Current"), encoding: .utf8),
              key.utf8.count == 64, key.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        return key
    }

    func select(_ plan: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(plan.utf8).write(to: directory.appending(path: "Current"), options: .atomic)
    }

    func remove() throws {
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }

    func file(plan: String, volume: Volume, revision: String, page: Int) -> URL {
        directory.appending(path: plan)
            .appending(path: volume.id.uuidString)
            .appending(path: revision)
            .appending(path: "\(page).png")
    }

    static func sourceRevision(_ volume: Volume) throws -> String {
        let attributes = try FileManager.default.attributesOfItem(atPath: volume.url.path)
        let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate ?? 0
        let size = (attributes[.size] as? NSNumber)?.uint64Value ?? 0
        let identity = Library.fileIdentity(volume.url) ?? ""
        return PageAIEngine.preloadDigest("\(volume.url.path)\n\(identity)\n\(modified)\n\(size)\n\(volume.count)")
    }
}

@MainActor @Observable
final class BookAIPreload {
    static let shared = BookAIPreload()

    struct Progress {
        let book: UUID
        let total: Int
        var completed = 0
        var stopped = false
        var error: String?
    }

    private(set) var progress: Progress?
    private(set) var running = false
    private(set) var selectionRevision = 0
    private(set) var completedPage: AIPageLocation?
    @ObservationIgnored private var job: Task<Void, Never>?

    func isRunning(for book: UUID) -> Bool { running && progress?.book == book }

    func start(_ plan: BookAIPlan, book: Book, in library: Library) {
        guard !running, !library.isPrivate, library.shelf.books.contains(where: { $0.id == book.id }) else { return }
        let total = book.volumes.reduce(0) { $0 + $1.count }
        guard total > 0 else { return }
        progress = Progress(book: book.id, total: total)
        completedPage = nil
        running = true
        let results = BookAIResults(directory: library.aiPreloadDirectory(for: book.id))
        let planKey = plan.key
        let pageCache = PageCache()
        job = Task(priority: .utility) {
            defer { running = false; job = nil }
            do {
                try results.select(planKey)
                selectionRevision += 1
                for volume in book.volumes {
                    try checkBook(book.id, volume: volume, in: library)
                    try await library.prepareCloudFile(volume)
                    try Task.checkCancellation()
                    let revision = try BookAIResults.sourceRevision(volume)
                    for page in 0..<volume.count {
                        try checkBook(book.id, volume: volume, in: library)
                        let file = results.file(plan: planKey, volume: volume, revision: revision, page: page)
                        if !FileManager.default.fileExists(atPath: file.path) {
                            let data = try await PageAIEngine.shared.preload(plan.requests, volume: volume, page: page, cache: pageCache)
                            try checkBook(book.id, volume: volume, in: library)
                            guard try BookAIResults.sourceRevision(volume) == revision else {
                                throw PageAIError("原文件已修改，请重新开始预加载。")
                            }
                            // Check membership and commit without suspending so a move into the private shelf can remove the results safely.
                            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                            try data.write(to: file, options: .atomic)
                        }
                        progress?.completed += 1
                        completedPage = AIPageLocation(volume: volume.id, page: page)
                        await Task.yield()
                    }
                }
            } catch is CancellationError {
                progress?.stopped = true
            } catch {
                if Task.isCancelled { progress?.stopped = true }
                else { progress?.error = error.localizedDescription }
            }
        }
    }

    func stop() { job?.cancel() }

    func stop(for books: Set<UUID>) {
        if let book = progress?.book, books.contains(book) { stop() }
    }

    func clear(for book: UUID, in library: Library) throws {
        guard !isRunning(for: book) else { return }
        try BookAIResults(directory: library.aiPreloadDirectory(for: book)).remove()
        if progress?.book == book { progress = nil }
        selectionRevision += 1
    }

    private func checkBook(_ id: UUID, volume: Volume, in library: Library) throws {
        try Task.checkCancellation()
        guard let current = library.shelf.books.first(where: { $0.id == id })?.volumes.first(where: { $0.id == volume.id }),
              current.url == volume.url, current.cloud == volume.cloud, current.count == volume.count else {
            throw PageAIError("漫画文件或书库位置已变化，预加载已停止。")
        }
    }
}

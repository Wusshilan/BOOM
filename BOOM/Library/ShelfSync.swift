import Foundation

struct SyncVersion: Codable, Comparable, Equatable {
    let time: Date
    let device: UUID

    static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.time != rhs.time { return lhs.time < rhs.time }
        return lhs.device.uuidString < rhs.device.uuidString
    }
}

struct SyncValue<Value: Codable>: Codable {
    let version: SyncVersion
    let value: Value
}

struct VolumeProgress: Codable, Equatable {
    var page: Int
    var completed: Bool
    var lastRead: Date?

    init(_ volume: Volume) {
        page = volume.page
        completed = volume.completed
        lastRead = volume.lastRead
    }
}

struct BookmarkKey: Codable, Hashable {
    let volume: UUID
    let page: Int
}

struct SyncSnapshot: Codable {
    var format = 1
    var books = [UUID: SyncValue<Book?>]()
    var progress = [UUID: SyncValue<VolumeProgress>]()
    var bookmarks = [BookmarkKey: SyncValue<Bool>]()
    var readings = [UUID: SyncValue<Reading>]()

    mutating func merge(_ other: Self) {
        Self.merge(&books, other.books)
        Self.merge(&progress, other.progress)
        Self.merge(&bookmarks, other.bookmarks)
        Self.merge(&readings, other.readings)
    }

    private static func merge<Key, Value>(_ local: inout [Key: SyncValue<Value>], _ remote: [Key: SyncValue<Value>]) {
        local.merge(remote) { $0.version < $1.version ? $1 : $0 }
    }

    var latest: Date {
        [books.values.map(\.version.time).max(), progress.values.map(\.version.time).max(),
         bookmarks.values.map(\.version.time).max(), readings.values.map(\.version.time).max()]
            .compactMap { $0 }.max() ?? .distantPast
    }
}

struct ShelfSync: Codable {
    static let folder = "BOOM-Sync"
    static let files = [folder, "files"]
    static let devices = [folder, "devices"]
    let location: WebDAVLocation
    var device = UUID()
    var selected = Set<UUID>()
    var outgoing = SyncSnapshot()
    var merged = SyncSnapshot()
    var pending: SyncVersion?
    var published: SyncVersion?

    mutating func record(previous: Shelf, current: Shelf, force: Set<UUID> = []) {
        guard !selected.isEmpty else { return }
        let before = Dictionary(previous.books.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let after = Dictionary(current.books.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let version = SyncVersion(time: max(Date(), merged.latest.addingTimeInterval(0.001)), device: device)
        var changes = SyncSnapshot()
        var volumeIDs = Set<UUID>()
        for id in selected {
            guard let book = after[id] else {
                if before[id] != nil {
                    changes.books[id] = SyncValue(version: version, value: nil)
                    selected.remove(id)
                }
                continue
            }
            let old = before[id]
            let oldManifest = merged.books[id]?.value
            let oldVolumes = Dictionary((old?.volumes ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let oldFiles = Dictionary((oldManifest?.volumes ?? []).map { ($0.id, $0.cloud) }, uniquingKeysWith: { first, _ in first })
            let initialize = force.contains(id) || oldManifest == nil
            var manifest = book
            for index in book.volumes.indices {
                let volume = book.volumes[index]
                let prior = oldVolumes[volume.id]
                volumeIDs.insert(volume.id)
                let oldFile = oldFiles[volume.id] ?? nil
                var entry = volume
                entry.cloud = volume.cloud ?? (prior?.url == volume.url ? oldFile : nil)
                    ?? managedFile(for: volume)
                entry.url = URL(fileURLWithPath: "/")
                entry.page = 0
                entry.lastRead = nil
                entry.completed = false
                entry.marks = []
                manifest.volumes[index] = entry
                let latest = VolumeProgress(volume)
                if initialize || prior?.page != latest.page || prior?.completed != latest.completed {
                    changes.progress[volume.id] = SyncValue(version: version, value: latest)
                }
                let priorMarks = initialize ? [] : prior?.marks ?? []
                for page in priorMarks.symmetricDifference(volume.marks) {
                    changes.bookmarks[BookmarkKey(volume: volume.id, page: page)] = SyncValue(version: version, value: volume.marks.contains(page))
                }
            }
            if initialize || manifest != oldManifest {
                changes.books[id] = SyncValue(version: version, value: manifest)
            }
        }
        let oldReadings = Dictionary(previous.readings.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let forcedVolumes = Set(force.compactMap { after[$0] }.flatMap(\.volumes).map(\.id))
        for reading in current.readings where volumeIDs.contains(reading.volume) {
            if forcedVolumes.contains(reading.volume) || oldReadings[reading.id] != reading {
                changes.readings[reading.id] = SyncValue(version: version, value: reading)
            }
        }
        guard changes.latest != .distantPast else { return }
        outgoing.merge(changes)
        merged.merge(changes)
        pending = version
    }

    private func managedFile(for volume: Volume) -> CloudFile {
        CloudFile(location: location, path: Self.files + [UUID().uuidString, volume.url.lastPathComponent])
    }

    func materialize(_ shelf: inout Shelf, cache: (UUID, CloudFile) -> URL, previous: SyncSnapshot) {
        let local = Dictionary(shelf.books.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let localVolumes = Dictionary(shelf.books.flatMap(\.volumes).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let previousSources = Dictionary(previous.books.values.compactMap(\.value).flatMap(\.volumes).map { ($0.id, $0.cloud) },
                                         uniquingKeysWith: { first, _ in first })
        let incoming = merged.books.keys.filter { merged.books[$0]?.version != previous.books[$0]?.version }
        let removed = Set(incoming.filter { merged.books[$0]?.value == nil })
        shelf.books.removeAll { removed.contains($0.id) }
        for id in incoming.sorted(by: { $0.uuidString < $1.uuidString }) {
            guard var book = merged.books[id]?.value, !book.volumes.isEmpty,
                  book.volumes.allSatisfy({ $0.count > 0 && $0.cloud != nil }) else { continue }
            for index in book.volumes.indices {
                let volume = book.volumes[index]
                guard let file = volume.cloud else { continue }
                if let existing = localVolumes[volume.id], (previousSources[volume.id] ?? nil) == file || existing.cloud == file {
                    book.volumes[index].url = existing.url
                    book.volumes[index].cloud = existing.cloud
                } else {
                    book.volumes[index].url = cache(volume.id, file)
                }
            }
            if let index = shelf.books.firstIndex(where: { $0.id == id }) { shelf.books[index] = book }
            else { shelf.books.append(book) }
        }
        let newManifests = Set(incoming)
        let affected = selected.union(newManifests)
        let marks = Dictionary(grouping: merged.bookmarks.filter { $0.value.value }, by: { $0.key.volume })
        var locations = [UUID: (Int, Int)]()
        for i in shelf.books.indices where affected.contains(shelf.books[i].id) {
            shelf.groups.append(contentsOf: shelf.books[i].groups.subtracting(shelf.groups).sorted())
            for j in shelf.books[i].volumes.indices {
                var volume = shelf.books[i].volumes[j]
                locations[volume.id] = (i, j)
                if let progress = merged.progress[volume.id],
                   newManifests.contains(shelf.books[i].id) || progress.version != previous.progress[volume.id]?.version {
                    volume.page = max(0, min(volume.count - 1, progress.value.page))
                    volume.completed = progress.value.completed
                    volume.lastRead = progress.value.lastRead
                }
                volume.marks = Set((marks[volume.id] ?? []).map(\.key.page).filter { (0..<volume.count).contains($0) })
                shelf.books[i].volumes[j] = volume
            }
        }
        let retained = Set(shelf.books.flatMap(\.volumes).map(\.id))
        let removedVolumes = Set(removed.compactMap { local[$0] }.flatMap(\.volumes).map(\.id)).subtracting(retained)
        shelf.readings.removeAll { removedVolumes.contains($0.volume) }
        let readingIndices = Dictionary(shelf.readings.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        for item in merged.readings.values where locations[item.value.volume] != nil {
            if let index = readingIndices[item.value.id] { shelf.readings[index] = item.value }
            else { shelf.readings.append(item.value) }
        }
        shelf.readings.sort { $0.start < $1.start }
    }
}

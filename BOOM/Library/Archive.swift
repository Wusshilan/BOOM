import Foundation

/// The index keeps archive offsets by entry number so duplicate and legacy filenames still open.
struct Member {
    let name: String
    let index: Int
}

final class ComicArchive {
    let url: URL
    private(set) var members = [Member]()
    private var cursor: OpaquePointer?
    private var position = -1
    private let memory: NSData?

    init(_ url: URL, bytes: Data? = nil) throws {
        self.url = url
        memory = bytes.map { $0 as NSData }
        try rewind()
        while let entry = try advance() {
            guard let path = archive_entry_pathname_utf8(entry) ?? archive_entry_pathname(entry) else { continue }
            var name = String(cString: path).replacingOccurrences(of: "\\", with: "/")
            while name.hasPrefix("./") { name.removeFirst(2) }
            if name.hasSuffix("/") || name.split(separator: "/").contains(where: { $0.hasPrefix(".") || $0 == "__MACOSX" }) { continue }
            members.append(Member(name: name, index: position))
        }
    }

    // A second cursor can inspect headers without rewinding the full-page reader.
    // The member table is immutable after indexing and shared by both cursors.
    init(sharingIndexOf archive: ComicArchive) throws {
        url = archive.url
        memory = archive.memory
        members = archive.members
        try rewind()
    }

    deinit {
        if let cursor { archive_read_free(cursor) }
    }

    private func failure() -> ReadingIssue {
        let message = archive_error_string(cursor).map { String(cString: $0) }
        return ReadingIssue(message ?? "无法读取压缩包，请检查文件是否完整或加密。")
    }

    private func rewind() throws {
        if let cursor { archive_read_free(cursor) }
        cursor = archive_read_new()
        guard let cursor else { throw ReadingIssue("无法创建解压器。") }
        archive_read_support_format_tar(cursor)
        archive_read_support_format_lha(cursor)
        archive_read_support_format_cab(cursor)
        archive_read_support_filter_gzip(cursor)
        archive_read_support_filter_bzip2(cursor)
        archive_read_support_filter_xz(cursor)
        archive_read_support_filter_zstd(cursor)
        archive_read_support_format_zip(cursor)
        archive_read_support_format_rar(cursor)
        archive_read_support_format_rar5(cursor)
        archive_read_support_format_7zip(cursor)
        let status = memory.map { archive_read_open_memory(cursor, $0.bytes, $0.length) }
            ?? archive_read_open_filename(cursor, url.path, 65536)
        guard status == 0 else { throw failure() }
        position = -1
    }

    private func advance() throws -> OpaquePointer? {
        try Task.checkCancellation()
        var entry: OpaquePointer?
        let result = archive_read_next_header(cursor, &entry)
        if result == 1 { return nil }
        guard (result == 0 || result == -20), let entry else { throw failure() }
        position += 1
        return entry
    }

    func data(_ member: Member, limit: Int = 128 * 1024 * 1024,
              prefixIsEnough: ((Data) -> Bool)? = nil) throws -> Data {
        if position >= member.index { try rewind() }
        while position < member.index {
            guard let entry = try advance() else { throw ReadingIssue("找不到 \(member.name)") }
            if position == member.index, archive_entry_size(entry) > limit { throw ReadingIssue("文件过大 \(member.name)") }
        }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            try Task.checkCancellation()
            let n = buffer.withUnsafeMutableBytes { archive_read_data(cursor, $0.baseAddress, $0.count) }
            if n == 0 { break }
            if n < 0 { throw failure() }
            guard n <= limit - data.count else { throw ReadingIssue("文件过大 \(member.name)") }
            data.append(contentsOf: buffer.prefix(n))
            if data.count == n, prefixIsEnough?(data) == true { break }
        }
        return data
    }

    private func xml(_ entry: Member) throws -> XMLDocument {
        let bytes = try data(entry, limit: 8 * 1024 * 1024)
        return try XMLDocument(data: bytes, options: [.nodeLoadExternalEntitiesNever])
    }

    func comicInfo() -> BookInfo {
        guard let entry = members.first(where: { $0.name.lowercased().split(separator: "/").last == "comicinfo.xml" }),
              let root = try? xml(entry).rootElement() else { return BookInfo() }
        func value(_ tag: String) -> String {
            root.elements(forName: tag).first?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        return BookInfo(title: value("Series").isEmpty ? value("Title") : value("Series"),
                        original: value("AlternateSeries"), author: value("Writer").isEmpty ? value("Penciller") : value("Writer"),
                        publisher: value("Publisher"), year: value("Year"), summary: value("Summary"))
    }

    /// Fixed-layout EPUBs store reading order in the OPF spine, independent of filename order.
    func epub() throws -> (BookInfo, [Member], Bool) {
        let lookup = Dictionary(members.map { ($0.name, $0) }, uniquingKeysWith: { left, _ in left })
        func resolve(_ path: String, from base: String) -> Member? {
            let decoded = String(path.prefix { $0 != "#" }).removingPercentEncoding ?? path
            let root = URL(fileURLWithPath: "/" + base).deletingLastPathComponent()
            let resolved = root.appendingPathComponent(decoded).standardizedFileURL.path
            return lookup[String(resolved.dropFirst())]
        }
        guard let container = lookup["META-INF/container.xml"],
              let path = try xml(container).nodes(forXPath: "//*[local-name()='rootfile']/@full-path").first?.stringValue,
              let package = lookup[path] else { throw ReadingIssue("无法找到 EPUB 书目。") }
        let opf = try xml(package)
        func field(_ name: String) -> String {
            (try? opf.nodes(forXPath: "//*[local-name()='\(name)']").first?.stringValue) ?? ""
        }
        let info = BookInfo(title: field("title"), author: field("creator"), publisher: field("publisher"),
                            year: String(field("date").prefix(4)), summary: field("description"))
        let rtl = try opf.nodes(forXPath: "//*[local-name()='spine']/@page-progression-direction").first?.stringValue == "rtl"
        var manifest = [String: Member]()
        for case let element as XMLElement in try opf.nodes(forXPath: "//*[local-name()='item']") {
            if let key = element.attribute(forName: "id")?.stringValue, let href = element.attribute(forName: "href")?.stringValue {
                manifest[key] = resolve(href, from: package.name)
            }
        }
        var pages = [Member]()
        for ref in try opf.nodes(forXPath: "//*[local-name()='itemref']/@idref") {
            guard let key = ref.stringValue, let entry = manifest[key] else { continue }
            if ComicSource.isImage(entry.name) { pages.append(entry); continue }
            let document = try xml(entry)
            let paths = try document.nodes(forXPath: "//*[local-name()='img']/@src | //*[local-name()='image']/@*[local-name()='href']")
            for node in paths {
                if let path = node.stringValue, let member = resolve(path, from: entry.name), ComicSource.isImage(member.name) {
                    pages.append(member)
                }
            }
        }
        guard !pages.isEmpty else { throw ReadingIssue("此 EPUB 中没有可读取的漫画图页。") }
        return (info, pages, rtl)
    }
}

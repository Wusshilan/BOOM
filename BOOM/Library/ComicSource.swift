import Foundation
import PDFKit
import ImageIO
import UniformTypeIdentifiers

final class ComicSource {
    static let formats: Set<String> = ["cbz", "cbr", "zip", "7z", "rar", "pdf", "epub",
                                       "cb7", "cbt", "tar", "tgz", "tbz", "tbz2", "txz", "gz", "bz2", "xz", "zst",
                                       "cab", "lzh", "lha"]
    static let images: Set<String> = ["jpg", "jpeg", "png", "gif", "heic", "heif", "webp", "avif", "bmp", "tiff", "tif",
                                      "jxl", "jp2", "jpf", "jpx", "j2k", "psd", "tga", "jfif", "jpe", "ico", "exr"]
    static func isImage(_ name: String) -> Bool { images.contains((name as NSString).pathExtension.lowercased()) }

    let url: URL
    private var pdf: PDFDocument?
    private var archive: ComicArchive?
    private var headerReader: ComicArchive?
    private var physicalOrder: [Int]?
    private var entries = [Member]()
    private var files = [URL]()
    private var multiPage: CGImageSource?
    private var memoryPages: ((Int) throws -> Data)?
    private var memoryPageCount = 0
    var info = BookInfo()
    var rtl = false
    var count: Int {
        if let multiPage { return CGImageSourceGetCount(multiPage) }
        if memoryPages != nil { return memoryPageCount }
        return pdf?.pageCount ?? (archive == nil ? files.count : entries.count)
    }

    init(_ url: URL, pageCount: Int, load: @escaping (Int) throws -> Data) throws {
        self.url = url
        guard pageCount > 0 else { throw ReadingIssue("没有可读的图页。") }
        memoryPageCount = pageCount
        memoryPages = load
    }

    init(_ url: URL, bytes: Data? = nil) throws {
        self.url = url
        let isDirectory = bytes == nil ? try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory : false
        if isDirectory == true {
            files = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
                .filter { Self.isImage($0.path) && !$0.hasDirectoryPath }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        } else if Self.isImage(url.path) {
            if let bytes {
                if ["tif", "tiff"].contains(url.pathExtension.lowercased()) {
                    multiPage = CGImageSourceCreateWithData(bytes as CFData, nil)
                }
                memoryPageCount = 1
                memoryPages = { _ in bytes }
            } else {
                if ["tif", "tiff"].contains(url.pathExtension.lowercased()) {
                    multiPage = CGImageSourceCreateWithURL(url as CFURL, nil)
                }
                files = [url]
            }
        } else if url.pathExtension.lowercased() == "pdf" {
            let document = bytes.map { PDFDocument(data: $0) } ?? PDFDocument(url: url)
            guard let doc = document, !doc.isLocked else { throw ReadingIssue("PDF 已锁定或损坏。") }
            pdf = doc
            info.title = doc.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String ?? ""
            info.author = doc.documentAttributes?[PDFDocumentAttribute.authorAttribute] as? String ?? ""
        } else {
            let source = try ComicArchive(url, bytes: bytes)
            archive = source
            if url.pathExtension.lowercased() == "epub" {
                (info, entries, rtl) = try source.epub()
            } else {
                info = source.comicInfo()
                entries = source.members.filter { Self.isImage($0.name) }
                    .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            }
        }
        guard count > 0 else { throw ReadingIssue("没有可读的图页。") }
    }

    private func displaySize(_ sheet: CGPDFPage) throws -> CGSize {
        let rect = sheet.getBoxRect(.cropBox).intersection(sheet.getBoxRect(.mediaBox))
        guard !rect.isEmpty, rect.width.isFinite, rect.height.isFinite else {
            throw ReadingIssue("PDF 页面尺寸无效。")
        }
        return sheet.rotationAngle % 180 == 0 ? rect.size : CGSize(width: rect.height, height: rect.width)
    }

    func render(_ page: Int, pixels: Int) throws -> CGImage {
        guard (0..<count).contains(page) else { throw ReadingIssue("此页已不存在，请重新定位文件。") }
        if let pdf, let sheet = pdf.page(at: page)?.pageRef {
            let pageSize = try displaySize(sheet)
            let scale = CGFloat(pixels) / max(1, pageSize.width, pageSize.height)
            let w = max(1, Int((pageSize.width * scale).rounded()))
            let h = max(1, Int((pageSize.height * scale).rounded()))
            let bounds = CGRect(x: 0, y: 0, width: w, height: h)
            guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { throw ReadingIssue("无法分配页面内存。") }
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(bounds)
            // getDrawingTransform can cap enlargement at 1x and center a tiny
            // page in the bitmap. Apply pixel scaling separately from crop and rotation.
            context.scaleBy(x: bounds.width / pageSize.width, y: bounds.height / pageSize.height)
            context.interpolationQuality = .high
            context.concatenate(sheet.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: pageSize),
                                                          rotate: 0, preserveAspectRatio: true))
            context.drawPDFPage(sheet)
            if let output = context.makeImage() { return output }
            throw ReadingIssue("无法绘制 PDF 页面。")
        }
        let source: CGImageSource?
        if let multiPage { source = multiPage }
        else if let archive {
            source = CGImageSourceCreateWithData(try archive.data(entries[page]) as CFData, nil)
        } else if let memoryPages {
            source = CGImageSourceCreateWithData(try memoryPages(page) as CFData, nil)
        } else if files.indices.contains(page) {
            source = CGImageSourceCreateWithURL(files[page] as CFURL, nil)
        } else { throw ReadingIssue("无法打开该页。") }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels, kCGImageSourceShouldCacheImmediately: true
        ]
        guard let source, let output = CGImageSourceCreateThumbnailAtIndex(source, multiPage == nil ? 0 : page, options as CFDictionary) else {
            throw ReadingIssue("第 \(page + 1) 页图像无法解码。")
        }
        return output
    }

    // Read orientation before pairing pages. ImageIO reports the pixel axes before
    // the EXIF transform used by render(), including the two mirrored quarter turns.
    private static func isLandscape(_ source: CGImageSource?, index: Int = 0) -> Bool? {
        guard let source, CGImageSourceGetCount(source) > index,
              let info = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
              let w = info[kCGImagePropertyPixelWidth] as? Int,
              let h = info[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0 else { return nil }
        let orientation = info[kCGImagePropertyOrientation] as? Int ?? 1
        return (5...8).contains(orientation) ? h > w : w > h
    }

    private func isLandscape(_ index: Int) throws -> Bool {
        if let sheet = pdf?.page(at: index)?.pageRef {
            let size = try displaySize(sheet)
            return size.width > size.height
        }
        if let multiPage { return Self.isLandscape(multiPage, index: index) ?? false }
        if let headerReader {
            var wide: Bool?
            let bytes = try headerReader.data(entries[index]) { prefix in
                let partial = CGImageSourceCreateIncremental(nil)
                CGImageSourceUpdateData(partial, prefix as CFData, false)
                wide = Self.isLandscape(partial)
                return wide != nil
            }
            return wide ?? Self.isLandscape(CGImageSourceCreateWithData(bytes as CFData, nil)) ?? false
        }
        if let memoryPages {
            return Self.isLandscape(CGImageSourceCreateWithData(try memoryPages(index) as CFData, nil)) ?? false
        }
        guard files.indices.contains(index) else { return false }
        return Self.isLandscape(CGImageSourceCreateWithURL(files[index] as CFURL, nil)) ?? false
    }

    struct OrientationIndex {
        var through = -1
        var scanned = 0
        var wide = IndexSet()
    }

    func scanOrientations(through requested: Int, into result: inout OrientationIndex) throws {
        let end = min(requested, count - 1)
        guard end > result.through else { return }
        // The ZIP/RAR entry order can differ from filename order or EPUB spine order.
        // Walk each physical member once, and keep the results in reading order.
        var lastMember = end
        if let archive {
            if headerReader == nil { headerReader = try ComicArchive(sharingIndexOf: archive) }
            if physicalOrder == nil { physicalOrder = entries.indices.sorted { entries[$0].index < entries[$1].index } }
            lastMember = entries[(result.through + 1)...end].lazy.map(\.index).max() ?? end
        }
        while result.scanned < count {
            try Task.checkCancellation()
            let page = physicalOrder?[result.scanned] ?? result.scanned
            let member = physicalOrder == nil ? page : entries[page].index
            guard member <= lastMember else { break }
            // A broken later page must not prevent the current page from opening.
            let wide = autoreleasepool { (try? isLandscape(page)) ?? false }
            try Task.checkCancellation()
            if wide { result.wide.insert(page) }
            result.scanned += 1
            // EPUB can reference the same image from multiple spine entries.
            if let order = physicalOrder {
                while result.scanned < order.count, entries[order[result.scanned]].index == member {
                    if wide { result.wide.insert(order[result.scanned]) }
                    result.scanned += 1
                }
            }
        }
        result.through = end
    }

    static func thumbnail(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw ReadingIssue("无法生成封面。")
        }
        CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: 0.86] as CFDictionary)
        guard CGImageDestinationFinalize(target) else { throw ReadingIssue("无法保存封面。") }
        return data as Data
    }
}

/// All seeks on a single archive cursor run serially, off the main thread.
actor PageCache {
    static let shared = PageCache()
    private var source: ComicSource?
    private var orientations = [UUID: ComicSource.OrientationIndex]()
    private let images = NSCache<NSString, CGImage>()

    private let session: PrivateSession?
    private var closed = false

    init(session: PrivateSession? = nil) {
        self.session = session
        images.totalCostLimit = 200 * 1024 * 1024
    }

    func close() {
        closed = true
        reset()
    }

    private func open(_ volume: Volume) throws -> ComicSource {
        if let session { return try session.source(volume) }
        return try ComicSource(volume.url)
    }

    func reset() {
        source = nil
        orientations.removeAll()
        images.removeAllObjects()
    }

    func landscapePages(_ volume: Volume, through index: Int) throws -> IndexSet {
        try Task.checkCancellation()
        guard !closed else { throw CancellationError() }
        let end = min(index, volume.count - 1)
        if let cached = orientations[volume.id], cached.through >= end { return cached.wide }
        if source?.url != volume.url { source = try open(volume) }
        guard let source else { throw ReadingIssue("无法读取文件。") }
        try source.scanOrientations(through: end, into: &orientations[volume.id, default: .init()])
        return orientations[volume.id]?.wide ?? []
    }

    func image(_ volume: Volume, page: Int, pixels: Int = 3000) throws -> CGImage {
        try Task.checkCancellation()
        guard !closed else { throw CancellationError() }
        let key = "\(volume.id)-\(page)-\(pixels)" as NSString
        if let existing = images.object(forKey: key) { return existing }
        if source?.url != volume.url { source = try open(volume) }
        guard let source else { throw ReadingIssue("无法读取文件。") }
        let image = try autoreleasepool { try source.render(page, pixels: pixels) }
        images.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
        return image
    }
}

struct Candidate: Identifiable {
    var volume: Volume
    let cover: Data
    var group: String
    var title: String
    var rtl: Bool
    var selected = true
    var id: UUID { volume.id }

    init(_ url: URL, group: String) throws {
        let source = try ComicSource(url)
        volume = Volume(url: url, count: source.count, info: source.info)
        cover = try ComicSource.thumbnail(source.render(0, pixels: 480))
        self.group = group
        title = source.info.title.isEmpty ? volume.name : source.info.title
        rtl = source.rtl
    }
}

struct ImportBatch: Identifiable {
    let id = UUID()
    var items = [Candidate]()
    var warnings = [String]()
    var failed = [URL]()
    var rootName = ""
    var appendTo: UUID?
    var openAfterImport = false
    var receivedFiles = [URL]()

    static func scan(_ urls: [URL], existing: Set<URL>, excluded: Set<String> = []) -> ImportBatch {
        var result = ImportBatch()
        var visited = existing
        let fm = FileManager.default

        func scanItem(_ url: URL, root: URL?, group: String) {
            guard !Task.isCancelled else { return }
            do {
                let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                if values.isSymbolicLink == true { return }
                let folder = values.isDirectory == true
                if folder {
                    let contents = try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)
                    let comics = contents.filter { $0.hasDirectoryPath || ComicSource.formats.contains($0.pathExtension.lowercased()) }
                    for entry in ChapterNumber.sortForImport(comics, fallbackName: \.lastPathComponent) {
                        let isBookFolder = root == nil && entry.hasDirectoryPath && ChapterNumber(entry.lastPathComponent) == nil
                        let section = isBookFolder ? entry.lastPathComponent : group
                        scanItem(entry, root: root ?? url, group: section)
                    }
                    guard contents.contains(where: { !$0.hasDirectoryPath && ComicSource.isImage($0.path) }) else { return }
                } else if !ComicSource.formats.contains(url.pathExtension.lowercased()) && !ComicSource.isImage(url.path) {
                    throw ReadingIssue("暂不支持此格式。")
                }
                if !excluded.isEmpty, let id = Library.fileIdentity(url), excluded.contains(id) { return }
                guard visited.insert(url).inserted else {
                    result.warnings.append("已跳过重复文件 · \(url.lastPathComponent)")
                    return
                }
                let candidate = try autoreleasepool { try Candidate(url, group: group) }
                result.items.append(candidate)
            } catch {
                result.failed.append(url)
                result.warnings.append("\(url.lastPathComponent) · \(error.localizedDescription)")
            }
        }

        let sources = ChapterNumber.sortForImport(urls.map { $0.standardizedFileURL.resolvingSymlinksInPath() },
                                                  fallbackName: \.path)
        for url in sources {
            let folder = url.hasDirectoryPath || (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            let isBookFolder = folder && (sources.count == 1 || ChapterNumber(url.lastPathComponent) == nil)
            let group = (isBookFolder ? url : url.deletingLastPathComponent()).lastPathComponent
            if result.rootName.isEmpty { result.rootName = group }
            scanItem(url, root: sources.count == 1 ? nil : url, group: group)
        }
        if result.items.isEmpty && result.warnings.isEmpty { result.warnings.append("没有找到支持的漫画或图片。") }
        return result
    }
}

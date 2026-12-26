import Foundation
import ImageIO

struct BookMatch: Identifiable {
    let id: String
    let source: String
    var info: BookInfo
    var aliases: [String] = []

    static func suggestedTitle(for book: Book) -> String {
        let title = seriesTitle(book.info.title)
        if title.hasSuffix("主线"), let first = book.volumes.first {
            let name = seriesTitle(first.name)
            if !name.isEmpty, name == title.dropLast(2).trimmingCharacters(in: .whitespaces) { return name }
        }
        return title
    }

    static func seriesTitle(_ raw: String) -> String {
        let title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = #"(?i)[\s._-]*(?:第\s*[0-9一二三四五六七八九十百]+\s*[卷话話册冊集期]|[＃#]\s*\d+|(?<![a-z])(?:v(?:ol(?:ume)?)?\.?|ch(?:apter)?\.?)\s*\d+|[\[【(（]\d+[\]】)）])$"#
        let cleaned = title.replacingOccurrences(of: suffix, with: "", options: .regularExpression)
        return cleaned.isEmpty ? title : cleaned
    }

    static func local(_ book: Book, query: String) -> [BookMatch] {
        var seen = Set<String>()
        var matches = [BookMatch]()
        for volume in book.volumes {
            var info = volume.info
            guard [info.original, info.author, info.firstPublication ?? "", info.year, info.summary].contains(where: { !$0.isEmpty }) else { continue }
            if info.title.isEmpty { info.title = seriesTitle(volume.name) }
            guard [info.title, info.original].contains(where: { $0.localizedStandardContains(query) }),
                  seen.insert([info.title, info.original, info.author, info.firstPublication ?? "", info.year].joined(separator: "\n")).inserted
            else { continue }
            matches.append(BookMatch(id: volume.id.uuidString, source: "文件内嵌", info: info))
            if matches.count == 6 { break }
        }
        return matches
    }

    func apply(to current: inout BookInfo, overwrite: Bool) {
        for key in [\BookInfo.title, \.author, \.original, \.year, \.summary] {
            let value = info[keyPath: key]
            if !value.isEmpty && (overwrite || current[keyPath: key].isEmpty) { current[keyPath: key] = value }
        }
        if let value = info.firstPublication, !value.isEmpty, overwrite || (current.firstPublication ?? "").isEmpty {
            current.firstPublication = value
        }
    }

    private var names: Set<String> {
        Set(allTitles.map(Self.nameKey).filter { !$0.isEmpty })
    }

    private var allTitles: [String] { [info.title, info.original] + aliases }

    private static func nameKey(_ value: String) -> String {
        value.precomposedStringWithCompatibilityMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    private func namesMatch(_ term: String) -> Bool { names.contains(Self.nameKey(term)) }

    private static func automaticMatches(_ results: [BookMatch], for book: Book, query: String) -> [BookMatch] {
        var candidates = results.filter { $0.namesMatch(query) }
        let original = nameKey(book.info.original)
        if !original.isEmpty, original != nameKey(query) {
            candidates = candidates.filter { $0.names.contains(original) }
        }
        let author = nameKey(book.info.author)
        if !author.isEmpty, candidates.contains(where: { nameKey($0.info.author) == author }) {
            candidates = candidates.filter { $0.info.author.isEmpty || nameKey($0.info.author) == author }
        }
        guard Dictionary(grouping: candidates, by: \.source).values.allSatisfy({ $0.count == 1 }),
              let primary = candidates.first else { return [] }

        let sameWork = candidates.dropFirst().allSatisfy { candidate in
            let namesInCommon = primary.names.intersection(candidate.names)
            let sameAuthor = !primary.info.author.isEmpty && nameKey(primary.info.author) == nameKey(candidate.info.author)
            let sameYear = !primary.info.year.isEmpty && primary.info.year == candidate.info.year
            let conflictingYears: Bool
            if let primaryYear = Int(primary.info.year), let candidateYear = Int(candidate.info.year) {
                conflictingYears = abs(primaryYear - candidateYear) > (namesInCommon.count > 1 ? 1 : 0)
            } else {
                conflictingYears = false
            }
            return !conflictingYears && (namesInCommon.count > 1 || sameAuthor || sameYear)
        }
        return sameWork ? candidates : []
    }

    struct Refresh {
        let info: BookInfo
        let cover: Data?
    }

    @MainActor
    static func refresh(_ book: Book, needsCover: Bool, session: URLSession = session) async throws -> Refresh? {
        let title = suggestedTitle(for: book)
        let original = book.info.original.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        var matches = [BookMatch]()
        try await search(title, session: session) { matches = $0 }
        var candidates = automaticMatches(matches, for: book, query: title)
        if candidates.isEmpty, !original.isEmpty, nameKey(original) != nameKey(title) {
            try await search(original, session: session) { matches = $0 }
            candidates = automaticMatches(matches, for: book, query: original)
        }
        guard let best = candidates.first else { return nil }
        var info = book.info
        if let matchedTitle = best.allTitles.first(where: { nameKey($0) == nameKey(title) }) { info.title = matchedTitle }
        if let author = candidates.lazy.map(\.info.author).first(where: { !$0.isEmpty }) { info.author = author }
        if info.original.isEmpty, let name = candidates.lazy.map(\.info.original).first(where: { !$0.isEmpty }) {
            info.original = name
        }
        if let first = singlePublication(candidates.compactMap(\.info.firstPublication)) { info.firstPublication = first }

        if needsCover {
            var tried = Set<URL>()
            for url in candidates.compactMap(\.info.coverURL) where tried.insert(url).inserted {
                try Task.checkCancellation()
                guard let data = try? await fetch(url, session: session), isHighResolutionCover(data) else { continue }
                info.coverURL = url
                return Refresh(info: info, cover: data)
            }
        }
        try Task.checkCancellation()
        return Refresh(info: info, cover: nil)
    }

    static func isHighResolutionCover(_ data: Data) -> Bool {
        guard data.count <= 20 * 1024 * 1024,
              let image = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              min(width, height) >= 420, max(width, height) >= 600, max(width, height) <= 12_000 else { return false }
        return CGImageSourceGetStatusAtIndex(image, 0) == .statusComplete
    }

    private static func singlePublication(_ values: [String]) -> String? {
        let placeholders: Set<String> = ["", "unknown", "none", "n/a", "-", "不明", "未知"]
        let names = values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !placeholders.contains(nameKey($0)) }
        guard let first = names.first else { return nil }
        let keys = Set(names.map { ComicBrand.find($0)?.id ?? nameKey($0) })
        return keys.count == 1 ? ComicBrand.find(first)?.name ?? first : nil
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 4
        config.timeoutIntervalForResource = 6
        config.httpAdditionalHeaders = ["User-Agent": "BOOMReader/0.1 (macOS comic library)"]
        return URLSession(configuration: config)
    }()

    private enum Batch {
        case matches(Catalog, [BookMatch])
        case detail(BookMatch)
        case failed
        case deadline
    }

    static var catalogNames: [String] { Catalog.allCases.map(\.rawValue) }

    @MainActor
    static func search(_ query: String, session: URLSession = session,
                       update: ([BookMatch]) -> Void) async throws {
        func rank(_ match: BookMatch) -> (Int, Int, Int, String) {
            let titleRank = match.namesMatch(query) ? 0 : match.names.contains(where: { $0.contains(nameKey(query)) }) ? 1 : 2
            let sourceRank = match.info.firstPublication == nil ? 1 : 0
            let authorRank = match.info.author.isEmpty ? 1 : 0
            return (titleRank, sourceRank, authorRank, match.id)
        }

        let failures = await withTaskGroup(of: Batch.self) { group in
            defer { group.cancelAll() }
            for source in Catalog.allCases {
                group.addTask {
                    do { return .matches(source, try await source.search(query, session: session)) }
                    catch { return .failed }
                }
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(7))
                return .deadline
            }
            var results = [BookMatch]()
            var failures = 0
            var pending = Catalog.allCases.count
            while pending > 0, let batch = await group.next() {
                guard !Task.isCancelled else { return 0 }
                pending -= 1
                switch batch {
                case .deadline:
                    return results.isEmpty ? Catalog.allCases.count : failures
                case .failed:
                    failures += 1
                    continue
                case .matches(let source, let matches):
                    guard !matches.isEmpty else { continue }
                    results += matches
                    if source == .updates {
                        let exact = matches.filter { $0.namesMatch(query) }
                        for match in (exact.isEmpty ? Array(matches.prefix(1)) : Array(exact.prefix(3))) {
                            group.addTask { .detail(await match.withMangaUpdatesDetails(session)) }
                            pending += 1
                        }
                    }
                case .detail(let match):
                    guard let index = results.firstIndex(where: { $0.id == match.id }) else { continue }
                    results[index] = match
                }
                results.sort { rank($0) < rank($1) }
                update(results)
            }
            return failures
        }
        try Task.checkCancellation()
        if failures == Catalog.allCases.count {
            throw ReadingIssue("书目服务暂时不可用，请检查网络后重试。")
        }
    }

    private enum Catalog: String, CaseIterable {
        case updates = "MangaUpdates"
        case kitsu = "Kitsu"
        case manga = "MangaDex"

        func search(_ query: String, session: URLSession) async throws -> [BookMatch] {
            let decoder = JSONDecoder()
            switch self {
            case .updates:
                return try await BookMatch.searchMangaUpdates(query, session: session)
            case .manga:
                struct Response: Decodable { let data: [Manga] }
                let url = try BookMatch.searchURL("https://api.mangadex.org/manga", items: [
                    .init(name: "title", value: query), .init(name: "limit", value: "8"),
                    .init(name: "includes[]", value: "author"), .init(name: "includes[]", value: "artist"),
                    .init(name: "includes[]", value: "cover_art")
                ])
                let data = try await BookMatch.fetch(url, session: session)
                return try decoder.decode(Response.self, from: data).data.compactMap { $0.match(query) }
            case .kitsu:
                struct Response: Decodable { let data: [KitsuManga] }
                let url = try BookMatch.searchURL("https://kitsu.io/api/edge/manga", items: [
                    .init(name: "filter[text]", value: query), .init(name: "page[limit]", value: "8")
                ])
                var request = URLRequest(url: url)
                request.setValue("application/vnd.api+json", forHTTPHeaderField: "Accept")
                let data = try await BookMatch.fetch(request, session: session)
                return try decoder.decode(Response.self, from: data).data.compactMap { $0.match(query) }
            }
        }
    }

    private static func searchURL(_ base: String, items: [URLQueryItem]) throws -> URL {
        var components = URLComponents(string: base)
        components?.queryItems = items
        let query = components?.percentEncodedQuery
        components?.percentEncodedQuery = query?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = components?.url else { throw URLError(.badURL) }
        return url
    }

    private static func year(_ date: String?) -> String {
        let prefix = String((date ?? "").prefix(4))
        return prefix.count == 4 && Int(prefix) != nil ? prefix : ""
    }

    private static func httpsImage(_ url: URL?, domain: String) -> URL? {
        guard let url, let host = url.host, url.scheme == "https",
              host == domain || host.hasSuffix("." + domain) else { return nil }
        return url
    }

    private struct KitsuManga: Decodable {
        struct Attributes: Decodable {
            struct Poster: Decodable { let original, large: URL? }
            let canonicalTitle: String
            let titles: [String: String]?
            let abbreviatedTitles: [String]?
            let subtype, ageRating, serialization, startDate: String?
            let posterImage: Poster?
        }
        let id: String
        let attributes: Attributes

        func match(_ query: String) -> BookMatch? {
            guard attributes.subtype != "novel", attributes.ageRating != "R18" else { return nil }
            let titles = attributes.titles ?? [:]
            let names = [attributes.canonicalTitle] + Array(titles.values) + (attributes.abbreviatedTitles ?? [])
            guard let matched = names.first(where: { $0.localizedStandardCompare(query) == .orderedSame })
                    ?? names.first(where: { $0.localizedStandardContains(query) }) else { return nil }
            let original: String?
            switch attributes.subtype {
            case "manhwa": original = titles["ko_kr"]
            case "manhua": original = titles["zh_cn"] ?? titles["zh_tw"]
            default: original = titles["ja_jp"]
            }
            let publications = attributes.serialization?.replacingOccurrences(of: " / ", with: ";")
                .components(separatedBy: CharacterSet(charactersIn: ",，;；、\n")) ?? []
            let cover = [attributes.posterImage?.original, attributes.posterImage?.large].lazy
                .compactMap { BookMatch.httpsImage($0, domain: "kitsu.app") }.first
            let info = BookInfo(title: matched, original: original ?? attributes.canonicalTitle,
                                firstPublication: BookMatch.singlePublication(publications),
                                year: BookMatch.year(attributes.startDate), coverURL: cover)
            return BookMatch(id: "kitsu-\(id)", source: Catalog.kitsu.rawValue, info: info, aliases: names)
        }
    }

    private struct MangaUpdatesSeries: Decodable {
        struct Artwork: Decodable {
            struct Sizes: Decodable { let original: URL? }
            let url: Sizes?
        }
        struct Author: Decodable { let name, type: String }
        struct Alias: Decodable { let title: String }
        struct Publication: Decodable { let publication_name: String }
        struct Genre: Decodable { let genre: String }
        let series_id: Int64
        let title: String
        let type, year: String?
        let image: Artwork?
        let authors: [Author]?
        let associated: [Alias]?
        let publications: [Publication]?
        let genres: [Genre]?
    }

    private static func searchMangaUpdates(_ query: String, session: URLSession) async throws -> [BookMatch] {
        struct Search: Encodable { let search: String; let perPage = 12 }
        struct Response: Decodable {
            struct Hit: Decodable { let record: MangaUpdatesSeries; let hit_title: String? }
            let results: [Hit]
        }
        var request = URLRequest(url: URL(string: "https://api.mangaupdates.com/v1/series/search")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(Search(search: query))
        let data = try await fetch(request, session: session)
        return try JSONDecoder().decode(Response.self, from: data).results.compactMap { hit in
            let record = hit.record
            let names = [hit.hit_title, record.title].compactMap { $0 }
            guard record.type != "Novel", record.genres?.contains(where: { $0.genre == "Adult" || $0.genre == "Hentai" }) != true,
                  let matched = names.first(where: { nameKey($0) == nameKey(query) })
                    ?? names.first(where: { $0.localizedStandardContains(query) })
            else { return nil }
            let info = BookInfo(title: matched, original: record.title, year: year(record.year),
                                coverURL: httpsImage(record.image?.url?.original, domain: "mangaupdates.com"))
            return BookMatch(id: "updates-\(record.series_id)", source: Catalog.updates.rawValue, info: info)
        }.prefix(8).map { $0 }
    }

    private func withMangaUpdatesDetails(_ session: URLSession) async -> BookMatch {
        guard let id = Int64(id.dropFirst("updates-".count)),
              let url = URL(string: "https://api.mangaupdates.com/v1/series/\(id)"),
              let data = try? await Self.fetch(url, session: session),
              let record = try? JSONDecoder().decode(MangaUpdatesSeries.self, from: data) else { return self }
        var result = self
        let authors = record.authors?.filter { $0.type == "Author" } ?? []
        result.info.author = (authors.isEmpty ? record.authors ?? [] : authors).map(\.name).joined(separator: "、")
        result.info.firstPublication = Self.singlePublication(record.publications?.map(\.publication_name) ?? [])
        result.info.coverURL = Self.httpsImage(record.image?.url?.original, domain: "mangaupdates.com") ?? info.coverURL
        result.aliases = record.associated?.map(\.title) ?? []
        return result
    }

    static func fetch(_ url: URL, session: URLSession = session) async throws -> Data {
        try await fetch(URLRequest(url: url), session: session)
    }

    private static func fetch(_ request: URLRequest, session: URLSession) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    private struct Manga: Decodable {
        struct Attributes: Decodable {
            let title: [String: String]
            let altTitles: [[String: String]]?
            let originalLanguage: String?
            let year: Int?
        }
        struct Relationship: Decodable {
            struct Details: Decodable { let name, fileName: String? }
            let type: String
            let attributes: Details?
        }
        let id: String
        let attributes: Attributes
        let relationships: [Relationship]

        func match(_ query: String) -> BookMatch? {
            guard !attributes.title.values.contains(where: {
                $0.range(of: #"(?i)\((?:fan|official) colou?red\)"#, options: .regularExpression) != nil
            }) else { return nil }
            let names = [attributes.title] + (attributes.altTitles ?? [])
            func name(_ language: String) -> String? { names.compactMap { $0[language] }.first }
            let exact = names.flatMap(\.values).first { $0.localizedStandardCompare(query) == .orderedSame }
            guard let title = exact ?? name("zh") ?? name("zh-hk") ?? name("en") ?? attributes.title.values.first else { return nil }
            let authors = relationships.filter { $0.type == "author" }.compactMap { $0.attributes?.name }
            let artists = relationships.filter { $0.type == "artist" }.compactMap { $0.attributes?.name }
            let file = relationships.first { $0.type == "cover_art" }?.attributes?.fileName
            let info = BookInfo(title: title, original: attributes.originalLanguage.flatMap(name) ?? name("en") ?? "",
                                author: (authors.isEmpty ? artists : authors).joined(separator: "、"), year: attributes.year.map(String.init) ?? "",
                                coverURL: file.flatMap { URL(string: "https://uploads.mangadex.org/covers/\(id)/\($0)") })
            return BookMatch(id: "manga-\(id)", source: Catalog.manga.rawValue, info: info, aliases: names.flatMap(\.values))
        }
    }
}

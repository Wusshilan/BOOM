// swiftc BOOM/Library/{Models,ComicBrand,BookMatch}.swift Tests/BookMatching.swift -o /tmp/boom-match-test && /tmp/boom-match-test
import Foundation
import ImageIO
import UniformTypeIdentifiers

private final class CatalogStub: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        let term = Self.bodyStream(request).flatMap { data in
            (try? JSONSerialization.jsonObject(with: Data(data.utf8)) as? [String: Any])?["search"] as? String
        }
        let query = term ?? URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value
        if query == "pending" { return }
        if query == "offline" {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let body: String
        switch url.host {
        case "www.comics.org":
            switch query {
            case "Marvel Example":
                body = #"{"next":null,"results":[{"id":42,"name":"Marvel Example","year_began":1963,"publisher":{"name":"Marvel"}}]}"#
            case "Marvel Relaunch":
                body = #"{"next":null,"results":[{"id":43,"name":"Marvel Relaunch","year_began":1963,"publisher":{"name":"Marvel"}},{"id":44,"name":"Marvel Relaunch","year_began":2014,"publisher":{"name":"Marvel"}}]}"#
            case "Marvel Partial":
                body = #"{"next":"https://www.comics.org/api/v2/series/?page=2","results":[{"id":45,"name":"Marvel Partial","publisher":{"name":"Marvel"}}]}"#
            default: body = #"{"next":null,"results":[]}"#
            }
        case "api.mangadex.org":
            if query == "A+B" { precondition(url.absoluteString.contains("A%2BB")) }
            body = query == "星图" ? """
            {"data":[{"id":"series","attributes":{"title":{"en":"Stars"},"originalLanguage":"ja",
            "altTitles":[{"ja":"星の地図"},{"zh":"星图"}],"year":1999},"relationships":[
            {"type":"author","attributes":{"name":"Artist"}},{"type":"cover_art","attributes":{"fileName":"photo.jpg"}}]},
            {"id":"colored","attributes":{"title":{"en":"Stars (Fan Colored)"},"originalLanguage":"ja",
            "altTitles":[{"ja":"星の地図"},{"zh":"星图"}],"year":1999},"relationships":[]}]}
            """ : #"{"data":[]}"#
        case "kitsu.io":
            body = query == "星图" ? """
            {"data":[{"id":"5","attributes":{"canonicalTitle":"Stars","subtype":"manga","titles":{"ja_jp":"星の地図"},
            "abbreviatedTitles":["星图"],"serialization":"Shounen Jump (Weekly)","startDate":"2000-01-01",
            "posterImage":{"original":"https://media.kitsu.app/cover.jpg","large":"https://media.kitsu.app/large.jpg"}}}]}
            """ : #"{"data":[]}"#
        case "api.mangaupdates.com" where url.path == "/v1/series/search":
            switch query {
            case "星图":
                body = #"{"results":[{"hit_title":"星图","record":{"series_id":10,"title":"Stars","type":"Manga","year":"1999"}}]}"#
            case "同名":
                body = #"{"results":[{"record":{"series_id":11,"title":"同名","year":"1999"}},{"record":{"series_id":12,"title":"同名","year":"2020"}}]}"#
            case "多个平台":
                body = #"{"results":[{"record":{"series_id":13,"title":"多个平台"}}]}"#
            default: body = #"{"results":[]}"#
            }
        case "api.mangaupdates.com" where url.path == "/v1/series/10":
            body = #"{"series_id":10,"title":"Stars","authors":[{"name":"Artist","type":"Author"}],"associated":[{"title":"星の地図"}],"publications":[{"publication_name":"Shuukan Shounen Jump"}],"publishers":[{"publisher_name":"Shueisha","type":"Original"}]}"#
        case "api.mangaupdates.com":
            body = #"{"series_id":13,"title":"多个平台","publications":[{"publication_name":"快看漫画"},{"publication_name":"哔哩哔哩漫画"}]}"#
        case "media.kitsu.app":
            respond(Self.image(width: 256, height: 400))
            return
        case "uploads.mangadex.org":
            precondition(url.path == "/covers/series/photo.jpg")
            respond(Self.image(width: 480, height: 750))
            return
        default: preconditionFailure("Unexpected request")
        }
        respond(Data(body.utf8))
    }

    private func respond(_ data: Data) {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func bodyStream(_ request: URLRequest) -> String? {
        if let body = request.httpBody { return String(decoding: body, as: UTF8.self) }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var buffer = [UInt8](repeating: 0, count: 1024)
        let count = stream.read(&buffer, maxLength: buffer.count)
        return count > 0 ? String(decoding: buffer.prefix(count), as: UTF8.self) : nil
    }

    private static func image(width: Int, height: Int) -> Data {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(destination))
        return data as Data
    }
}

@main
struct BookMatchingTests {
    @MainActor static func main() async throws {
        let volume = Volume(url: URL(fileURLWithPath: "/test/星图#001.pdf"), count: 3, info: BookInfo(author: "作者"))
        let book = Book(info: BookInfo(title: "星图主线"), volumes: [volume, volume])
        precondition(BookMatch.suggestedTitle(for: book) == "星图")
        precondition(BookMatch.local(book, query: "星图").count == 1)
        precondition(BookMatch.local(book, query: "其他").isEmpty)
        for (raw, title) in [(" 星图 第十二卷 ", "星图"), ("Star Vol. 03", "Star"), ("星图【03】", "星图"),
                             ("20世纪少年", "20世纪少年"), ("Bleach 12", "Bleach 12"), ("#001", "#001")] {
            precondition(BookMatch.seriesTitle(raw) == title, raw)
        }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CatalogStub.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        var matches = [BookMatch]()
        try await BookMatch.search("星图", session: session) { matches = $0 }
        precondition(matches.count == 3)
        let match = matches.first { $0.id == "updates-10" }!
        precondition(match.info.firstPublication == "周刊少年 Jump" && match.info.author == "Artist")
        var current = BookInfo(title: "自定义", author: "保留", publisher: "集英社", summary: "简介")
        precondition(ComicBrand.find(for: current)?.id == "shueisha")
        match.apply(to: &current, overwrite: false)
        precondition(current.author == "保留" && current.title == "自定义" && current.publisher == "集英社")
        precondition(ComicBrand.find(for: current)?.id == "weekly_shonen_jump")
        match.apply(to: &current, overwrite: true)
        precondition(current.author == "Artist" && current.summary == "简介")

        let refreshed = try await BookMatch.refresh(book, needsCover: true, session: session)
        precondition(refreshed?.info.title == "星图" && refreshed?.info.author == "Artist")
        precondition(refreshed?.info.coverURL == nil && refreshed?.cover == nil)
        precondition(ComicBrand.find(for: refreshed!.info)?.id == "weekly_shonen_jump")
        var chosen = book
        chosen.info.coverURL = URL(string: "https://uploads.mangadex.org/covers/series/photo.jpg")
        chosen.info.firstPublication = "手动确认的刊物"
        let restored = try await BookMatch.refresh(chosen, needsCover: true, session: session)
        precondition(restored?.cover != nil && restored?.info.coverURL == chosen.info.coverURL)
        precondition(restored?.info.firstPublication == chosen.info.firstPublication)

        let translation = Book(info: BookInfo(title: "漫威中文版", original: "Marvel Example", publisher: "东立"), volumes: [volume])
        let translated = try await BookMatch.refresh(translation, needsCover: true, session: session)
        precondition(translated?.info.title == "漫威中文版" && translated?.info.publisher == "东立")
        precondition(translated?.info.publicationDisplayName == nil && translated?.cover == nil)
        precondition(translated.flatMap { ComicBrand.find(for: $0.info)?.id } == "marvel")
        precondition(BookInfo(firstPublication: "Marvel Comics").publicationDisplayName == nil)

        for name in ["Marvel Relaunch", "Marvel Partial"] {
            let unresolved = try await BookMatch.refresh(Book(info: BookInfo(title: name), volumes: []), needsCover: false, session: session)
            precondition(unresolved == nil)
        }
        let conflicting = Book(info: BookInfo(title: "星图", author: "Different author"), volumes: [])
        let conflict = try await BookMatch.refresh(conflicting, needsCover: false, session: session)
        precondition(conflict == nil)
        precondition(ComicBrand.find("Jump+")?.id == "shonen_jump_plus")
        precondition(ComicBrand.find("快看漫畫")?.id == "kuaikan")
        for (name, id) in [("漫威", "marvel"), ("ＤＣ Ｃｏｍｉｃｓ", "dc"), ("Image Comics", "image_comics"),
                           ("Dark Horse", "dark_horse"), ("集英社", "shueisha"), ("講談社", "kodansha"),
                           ("小学館", "shogakukan"), ("東立", "tong_li")] {
            let brand = ComicBrand.find(for: BookInfo(publisher: name))
            precondition(brand?.id == id && brand?.isPublisher == true, name)
            precondition(ComicBrand.find(for: BookInfo(firstPublication: name))?.id == id, name)
        }
        precondition(ComicBrand.find(for: BookInfo(publisher: "Marvel", firstPublication: "其他刊物"))?.id == "marvel")
        precondition(ComicBrand.find(for: BookInfo(publisher: "DC Comics", serialization: "周刊少年 Jump"))?.id == "dc")
        precondition(ComicBrand.find(for: BookInfo(publisher: "Image")) == nil)
        precondition(ComicBrand.find(for: BookInfo(publisher: "DC Black Label")) == nil)
        precondition(ComicBrand.find(for: BookInfo(publisher: "周刊少年 Jump")) == nil)
        let legacy = try JSONDecoder().decode(BookInfo.self, from: Data(#"{"title":"旧书","original":"","author":"","publisher":"DC Comics","year":"","summary":""}"#.utf8))
        precondition(legacy.title == "旧书" && legacy.firstPublication == nil)
        precondition(ComicBrand.find(for: legacy)?.id == "dc")

        let ambiguous = Book(info: BookInfo(title: "同名"), volumes: [volume])
        let ambiguousRefresh = try await BookMatch.refresh(ambiguous, needsCover: false, session: session)
        precondition(ambiguousRefresh == nil)
        let multiple = Book(info: BookInfo(title: "多个平台"), volumes: [volume])
        let multipleRefresh = try await BookMatch.refresh(multiple, needsCover: false, session: session)
        precondition(multipleRefresh != nil && multipleRefresh?.info.firstPublication == nil)
        try await BookMatch.search("A+B", session: session) { _ in preconditionFailure() }
        try await BookMatch.search("missing", session: session) { _ in preconditionFailure() }
        do {
            try await BookMatch.search("offline", session: session) { _ in preconditionFailure() }
            preconditionFailure("Network failure must differ from no matches")
        } catch is ReadingIssue {}
        let pending = Task {
            try await BookMatch.search("pending", session: session) { _ in preconditionFailure("Late result") }
        }
        try await Task.sleep(for: .milliseconds(30))
        pending.cancel()
        do {
            try await pending.value
            preconditionFailure("Cancellation ignored")
        } catch is CancellationError {}
        print("Book matching tests passed")
    }
}

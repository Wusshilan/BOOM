import CoreGraphics
import CoreML
import CryptoKit
import Foundation
import ImageIO
import Security
import UniformTypeIdentifiers

enum PageAIOperation: String, CaseIterable, Sendable {
    case enhance, colorize

    var title: String { self == .enhance ? "画质增强" : "AI 上色" }
}

enum PageAIProvider: String, CaseIterable, Sendable {
    case local, custom, replicate

    var title: String {
        switch self {
        case .local: "本机模型"
        case .custom: "自定义 API"
        case .replicate: "Replicate"
        }
    }
}

enum PageAIEnhancer: String, CaseIterable, Sendable {
    case waifu2x, anime4k, realESRGAN

    static let defaultModel: Self = .waifu2x

    var title: String {
        switch self {
        case .realESRGAN: "Real-ESRGAN"
        case .waifu2x: "Waifu2x · 2×"
        case .anime4k: "Anime4K · 2×"
        }
    }

    var bundledResource: String? {
        switch self {
        case .realESRGAN: nil
        case .waifu2x: "BOOMWaifu2x"
        case .anime4k: "BOOMAnime4K"
        }
    }
}

struct PageAIRequest: Sendable {
    let operation: PageAIOperation
    let provider: PageAIProvider
    let address: String
    var enhancer: PageAIEnhancer = .defaultModel

    var account: String { operation.rawValue + "." + provider.rawValue + "." + address }

    func endpoint() throws -> URL {
        guard let parts = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              let url = parts.url, let host = parts.host?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.fragment == nil, parts.query == nil,
              parts.scheme == "https" || (parts.scheme == "http" && ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)) else {
            throw PageAIError("请输入 HTTPS 接口地址。本机接口可使用 localhost 或 127.0.0.1。")
        }
        return url
    }

    func readKey() throws -> String? {
        var query = keyQuery
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        switch SecItemCopyMatching(query as CFDictionary, &result) {
        case errSecItemNotFound: return nil
        case errSecSuccess: return (result as? Data).flatMap { String(data: $0, encoding: .utf8) }
        default: throw PageAIError("无法读取钥匙串中的 API Key。")
        }
    }

    func saveKey(_ key: String) throws {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.contains(where: { $0.isNewline }) else { throw PageAIError("API Key 只能有一行。") }
        if key.isEmpty {
            let status = SecItemDelete(keyQuery as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw PageAIError("无法删除钥匙串中的 API Key。")
            }
            return
        }
        let value = [kSecValueData as String: Data(key.utf8)]
        let status = SecItemUpdate(keyQuery as CFDictionary, value as CFDictionary)
        if status == errSecSuccess { return }
        if status == errSecItemNotFound,
           SecItemAdd(keyQuery.merging(value) { _, new in new } as CFDictionary, nil) == errSecSuccess { return }
        throw PageAIError("无法将 API Key 保存到钥匙串。")
    }

    private var keyQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "app.boom.localreader.page-ai",
         kSecAttrAccount as String: account]
    }
}

struct PageAIError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

actor PageAIEngine {
    static let shared = PageAIEngine()
    private static let directory = URL.cachesDirectory.appending(path: "app.boom.localreader/PageAI", directoryHint: .isDirectory)
    private static let models = directory.appending(path: "Models", directoryHint: .isDirectory)
    private static let pages = directory.appending(path: "Pages", directoryHint: .isDirectory)
    private var localModels = [PageAIOperation: MLModel]()
    private var bundledModel: (name: String, model: MLModel)?
    private var installs = [PageAIOperation: Task<URL, Error>]()
    private var cacheGeneration = 0

    static func modelDownloadSizeIfNeeded(for operation: PageAIOperation, enhancer: PageAIEnhancer = .defaultModel,
                                          defaults: UserDefaults = .standard) -> Int? {
        if operation == .enhance, enhancer.bundledResource != nil { return nil }
        let release = ModelRelease(operation)
        guard !defaults.bool(forKey: release.downloadConsentKey),
              !FileManager.default.fileExists(atPath: release.destination.path) else { return nil }
        return release.bytes
    }

    static func approveModelDownload(for operation: PageAIOperation, defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: ModelRelease(operation).downloadConsentKey)
    }

    private static func cacheIdentity(_ request: PageAIRequest) -> String {
        let bundled = request.operation == .enhance ? request.enhancer.bundledResource : nil
        let version = request.provider == .local ? bundled.map { $0 + "-v1" } ?? ModelRelease(request.operation).digest : "remote-v1"
        return request.account + "." + version
    }

    static func preloadDigest(_ value: String) -> String { digest(Data(value.utf8)) }

    static func preloadKey(for requests: [PageAIRequest]) -> String {
        preloadDigest(requests.map(cacheIdentity).joined(separator: "\n"))
    }

    func preload(_ requests: [PageAIRequest], volume: Volume, page: Int, cache: PageCache) async throws -> Data {
        guard let first = requests.first else { throw PageAIError("请选择预加载项目。") }
        var image = try await cache.image(volume, page: page, pixels: Self.inputPixels(for: first))
        for request in requests {
            image = try await run(request, image: image, cacheResult: false)
        }
        try Task.checkCancellation()
        return try Self.png(image)
    }

    nonisolated static func preloadedImages(_ files: [AIPageLocation: URL]) async -> [AIPageLocation: CGImage] {
        files.compactMapValues { file in
            guard !Task.isCancelled, let data = try? Data(contentsOf: file) else { return nil }
            return try? Self.decode(data)
        }
    }

    nonisolated static func inputPixels(for request: PageAIRequest) -> Int {
        request.operation == .colorize && request.provider == .local ? 3000 : 1600
    }

    func run(_ request: PageAIRequest, image: CGImage, cacheResult: Bool = true) async throws -> CGImage {
        try Task.checkCancellation()
        let generation = cacheGeneration
        let input = try Self.png(image)
        let bundled = request.operation == .enhance ? request.enhancer.bundledResource : nil
        let key = Self.preloadDigest(Self.cacheIdentity(request) + "." + Self.digest(input))
        let file = Self.pages.appending(path: key + ".png")
        if let cached = try? Data(contentsOf: file), let output = try? Self.decode(cached) { return output }

        let output: CGImage
        switch request.provider {
        case .local:
            let model: MLModel
            if let bundled { model = try localModel(named: bundled) }
            else { model = try await localModel(for: request.operation) }
            try Task.checkCancellation()
            output = try PageAILocal.run(request.operation, model: model, image: image, enhancer: request.enhancer)
        case .custom, .replicate:
            let result = try await PageAIRemote.run(request, png: input)
            output = try Self.decode(result)
            let ratio = Double(image.width) / Double(image.height)
            let returnedRatio = Double(output.width) / Double(output.height)
            guard abs(returnedRatio / ratio - 1) < 0.025 else {
                throw PageAIError("接口返回的图片比例与原页不符。")
            }
        }
        try Task.checkCancellation()
        if cacheResult, cacheGeneration == generation, let data = try? Self.png(output) { try? store(data, at: file) }
        return output
    }

    func clearPages() throws {
        cacheGeneration += 1
        if FileManager.default.fileExists(atPath: Self.pages.path) {
            try FileManager.default.removeItem(at: Self.pages)
        }
    }

    private func store(_ data: Data, at url: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: Self.pages, withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        let files = try fm.contentsOfDirectory(at: Self.pages, includingPropertiesForKeys: Array(keys))
            .compactMap { file -> (URL, Int, Date)? in
                guard let info = try? file.resourceValues(forKeys: keys), let size = info.fileSize else { return nil }
                return (file, size, info.contentModificationDate ?? .distantPast)
            }.sorted { $0.2 > $1.2 }
        var used = 0
        for (file, size, _) in files {
            used += size
            if used > 384 * 1024 * 1024 { try? fm.removeItem(at: file) }
        }
    }

    private func localModel(for operation: PageAIOperation) async throws -> MLModel {
        if let model = localModels[operation] { return model }
        let release = ModelRelease(operation)
        let destination = release.destination
        if !FileManager.default.fileExists(atPath: destination.path) {
            if let install = installs[operation] {
                _ = try await install.value
            } else {
                let install = Task.detached(priority: .utility) { try await Self.install(release, into: destination) }
                installs[operation] = install
                defer { installs[operation] = nil }
                _ = try await install.value
            }
        }
        if let model = localModels[operation] { return model }
        try Task.checkCancellation()
        let model = try MLModel(contentsOf: destination, configuration: MLModelConfiguration())
        localModels[operation] = model
        return model
    }

    private func localModel(named name: String) throws -> MLModel {
        if let bundledModel, bundledModel.name == name { return bundledModel.model }
        guard let url = Bundle.main.url(forResource: name, withExtension: "mlmodelc") else {
            throw PageAIError("应用缺少所选的本机模型。")
        }
        let model = try MLModel(contentsOf: url, configuration: MLModelConfiguration())
        bundledModel = (name, model)
        return model
    }

    private struct ModelRelease: Sendable {
        let url: URL
        let package: String
        let digest: String
        let bytes: Int

        var destination: URL { PageAIEngine.models.appending(path: digest + ".mlmodelc", directoryHint: .isDirectory) }
        var downloadConsentKey: String { "aiModelDownloadApproved." + digest }

        init(_ operation: PageAIOperation) {
            switch operation {
            case .enhance:
                url = URL(string: "https://api.github.com/repos/hanxiao/real-esrgan-coreml/releases/assets/374656247")!
                package = "RealESRGAN_animevideo_522_fp16.mlpackage"
                digest = "0e83446f03b4c0a60c970da02d70d10af14949c169714f9ad8e8ea3e479b145b"
                bytes = 1_170_232
            case .colorize:
                url = URL(string: "https://api.github.com/repos/john-rocky/CoreML-Models/releases/assets/387730180")!
                package = "DDColor_Tiny.mlpackage"
                digest = "920cb2be04fc6ee838a6fc1b3bef2aecd41f394feb3847335e7e9831f42f46b1"
                bytes = 212_344_570
            }
        }
    }

    private static func install(_ release: ModelRelease, into destination: URL) async throws -> URL {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appending(path: "boom-model-" + UUID().uuidString, directoryHint: .isDirectory)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 900
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: release.url)
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        let (download, response) = try await session.download(for: request)
        defer { try? fm.removeItem(at: download) }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              try download.resourceValues(forKeys: [.fileSizeKey]).fileSize == release.bytes else {
            throw PageAIError("模型下载不完整，请重试。")
        }
        let stream = try FileHandle(forReadingFrom: download)
        defer { try? stream.close() }
        var hash = SHA256()
        while let chunk = try stream.read(upToCount: 1_048_576), !chunk.isEmpty { hash.update(data: chunk) }
        guard hex(hash.finalize()) == release.digest else { throw PageAIError("模型文件校验失败，请重试。") }

        let unzip = Process()
        unzip.executableURL = URL(filePath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", download.path, staging.path]
        try unzip.run()
        unzip.waitUntilExit()
        guard unzip.terminationStatus == 0 else { throw PageAIError("无法解压本机模型。") }
        let package = staging.appending(path: release.package)
        let compiled = try await MLModel.compileModel(at: package)
        defer { try? fm.removeItem(at: compiled) }
        try fm.createDirectory(at: models, withIntermediateDirectories: true)
        let temporaryModel = models.appending(path: UUID().uuidString + ".mlmodelc", directoryHint: .isDirectory)
        defer { try? fm.removeItem(at: temporaryModel) }
        try fm.copyItem(at: compiled, to: temporaryModel)
        try fm.moveItem(at: temporaryModel, to: destination)
        return destination
    }

    private static func digest(_ data: Data) -> String { hex(SHA256.hash(data: data)) }
    private static func hex(_ hash: SHA256.Digest) -> String { hash.map { String(format: "%02x", $0) }.joined() }

    private static func png(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let output = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw PageAIError("无法编码漫画页。")
        }
        CGImageDestinationAddImage(output, image, nil)
        guard CGImageDestinationFinalize(output) else { throw PageAIError("无法编码漫画页。") }
        return data as Data
    }

    private static func decode(_ data: Data) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...16_384).contains(width), (1...16_384).contains(height), width * height <= 48_000_000,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 3600, kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { throw PageAIError("接口没有返回有效的单页图片。") }
        return image
    }
}

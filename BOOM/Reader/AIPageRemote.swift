import Foundation

enum PageAIRemote {
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static let api = URL(string: "https://api.replicate.com/v1/")!
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 55
        configuration.timeoutIntervalForResource = 130
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        return URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }()

    private struct Input: Encodable {
        let operation: PageAIOperation.RawValue
        let image: Data
    }

    static func run(_ request: PageAIRequest, png: Data) async throws -> Data {
        let key = try request.readKey()
        if request.provider == .custom {
            let body = try JSONEncoder().encode(Input(operation: request.operation.rawValue, image: png))
            return try await fetch(makeRequest(try request.endpoint(), key: key, body: body))
        }
        guard request.operation == .enhance, let key else { throw PageAIError("请先保存 Replicate API Key。") }
        return try await replicate(png, key: key)
    }

    private struct Model: Decodable {
        struct Version: Decodable { let id: String }
        let latest_version: Version
    }

    private struct Prediction: Decodable {
        let id: String
        let status: String
        let output: URL?
    }

    private static func replicate(_ png: Data, key: String) async throws -> Data {
        let model = api.appending(path: "models/nightmareai/real-esrgan")
        let metadata = try JSONDecoder().decode(Model.self, from: await fetch(makeRequest(model, key: key)))
        let body = try JSONSerialization.data(withJSONObject: [
            "version": metadata.latest_version.id,
            "input": ["image": "data:image/png;base64," + png.base64EncodedString(), "scale": 2, "face_enhance": false]
        ])
        let predictions = api.appending(path: "predictions")
        var request = makeRequest(predictions, key: key, body: body)
        request.setValue("wait=10", forHTTPHeaderField: "Prefer")
        let decoder = JSONDecoder()
        var prediction = try decoder.decode(Prediction.self, from: await fetch(request))
        guard !prediction.id.isEmpty, prediction.id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else {
            throw PageAIError("Replicate 返回了无效的任务编号。")
        }
        let job = predictions.appending(path: prediction.id)
        let deadline = ContinuousClock.now + .seconds(110)
        do {
            while prediction.status == "starting" || prediction.status == "processing" {
                guard ContinuousClock.now < deadline else { throw PageAIError("Replicate 处理超时。") }
                try await Task.sleep(for: .seconds(1))
                prediction = try decoder.decode(Prediction.self, from: await fetch(makeRequest(job, key: key)))
            }
        } catch {
            _ = Task.detached { try? await fetch(makeRequest(job.appending(path: "cancel"), key: key, method: "POST")) }
            throw error
        }
        guard prediction.status == "succeeded", let output = prediction.output, output.scheme == "https",
              let host = output.host?.lowercased(), host == "replicate.delivery" || host.hasSuffix(".replicate.delivery") else {
            throw PageAIError("Replicate 未返回处理后的漫画页。")
        }
        return try await fetch(makeRequest(output))
    }

    private static func makeRequest(_ url: URL, key: String? = nil, body: Data? = nil, method: String? = nil) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method ?? (body == nil ? "GET" : "POST")
        if let key { request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        return request
    }

    private static func fetch(_ request: URLRequest) async throws -> Data {
        let (file, response) = try await session.download(for: request)
        defer { try? FileManager.default.removeItem(at: file) }
        guard let response = response as? HTTPURLResponse else { throw PageAIError("接口未返回有效的 HTTP 响应。") }
        guard (200..<300).contains(response.statusCode) else {
            throw PageAIError("接口请求失败（HTTP \(response.statusCode)）。")
        }
        let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard (1...48_000_000).contains(size) else { throw PageAIError("接口返回空文件或文件过大。") }
        return try Data(contentsOf: file)
    }
}

import SwiftUI

struct AIPageLocation: Hashable {
    let volume: UUID
    let page: Int
}

@MainActor
@Observable
final class ReaderAIState {
    var enhanceProvider = PageAIProvider(rawValue: UserDefaults.standard.string(forKey: "aiEnhanceProvider") ?? "") ?? .local {
        didSet { UserDefaults.standard.set(enhanceProvider.rawValue, forKey: "aiEnhanceProvider"); reset(.enhance) }
    }
    var enhancer = UserDefaults.standard.string(forKey: "aiLocalEnhancer").flatMap(PageAIEnhancer.init(rawValue:)) ?? .defaultModel {
        didSet {
            guard enhancer != oldValue else { return }
            UserDefaults.standard.set(enhancer.rawValue, forKey: "aiLocalEnhancer")
            reset(.enhance)
        }
    }
    var colorProvider = PageAIProvider(rawValue: UserDefaults.standard.string(forKey: "aiColorProvider") ?? "") ?? .local {
        didSet { UserDefaults.standard.set(colorProvider.rawValue, forKey: "aiColorProvider"); reset(.colorize) }
    }
    var enhanceEnabled = UserDefaults.standard.bool(forKey: "aiAutomatic") {
        didSet {
            guard enhanceEnabled != oldValue else { return }
            UserDefaults.standard.set(enhanceEnabled, forKey: "aiAutomatic")
            enabledChanged(.enhance)
        }
    }
    var colorEnabled = UserDefaults.standard.bool(forKey: "aiColorEnabled") {
        didSet {
            guard colorEnabled != oldValue else { return }
            UserDefaults.standard.set(colorEnabled, forKey: "aiColorEnabled")
            enabledChanged(.colorize)
        }
    }
    var showOriginal = false { didSet { revision += 1 } }
    var automaticWork: PageAIOperation?
    var localError = false
    var working: PageAIOperation?
    var message: String?
    var retry = 0
    private(set) var revision = 0
    private var enhanced = [AIPageLocation: CGImage]()
    private var colored = [AIPageLocation: CGImage]()
    private struct CombinedColor {
        let input: CGImage
        let output: CGImage
    }
    private var combinedColors = [AIPageLocation: CombinedColor]()
    private var lastEnhancementDuration: Duration?
    private var cacheGeneration = 0
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var jobID: UUID?

    var displayed: [AIPageLocation: CGImage] {
        showOriginal ? [:] : selectedImages
    }

    private var selectedImages: [AIPageLocation: CGImage] {
        var selection = enhanceEnabled ? enhanced : [:]
        guard colorEnabled else { return selection }
        for (location, image) in colored where selection[location] == nil || colorProvider != .local {
            selection[location] = image
        }
        if enhanceEnabled {
            for (location, combined) in combinedColors where enhanced[location] === combined.input {
                selection[location] = combined.output
            }
        }
        return selection
    }

    var hasLocalWork: Bool { runsLocally(.enhance) || runsLocally(.colorize) }

    func isEnabled(_ operation: PageAIOperation) -> Bool { operation == .enhance ? enhanceEnabled : colorEnabled }

    func setEnabled(_ operation: PageAIOperation, _ enabled: Bool) {
        if operation == .enhance { enhanceEnabled = enabled }
        else { colorEnabled = enabled }
    }

    func setProvider(_ operation: PageAIOperation, _ provider: PageAIProvider) {
        if operation == .enhance {
            if enhanceProvider != provider { enhanceProvider = provider }
        } else if colorProvider != provider { colorProvider = provider }
    }

    private func runsLocally(_ operation: PageAIOperation) -> Bool {
        isEnabled(operation) && (operation == .enhance ? enhanceProvider : colorProvider) == .local
    }

    private func enabledChanged(_ operation: PageAIOperation) {
        if isEnabled(operation) {
            if showOriginal { showOriginal = false }
        } else if working == operation {
            cancel()
        }
        cacheGeneration += 1
        retry += 1
        revision += 1
        message = nil
        localError = false
    }

    func request(_ operation: PageAIOperation) -> PageAIRequest {
        let provider = operation == .enhance ? enhanceProvider : colorProvider
        let address = provider == .custom ? UserDefaults.standard.string(forKey: addressKey(operation)) ?? "" : ""
        return PageAIRequest(operation: operation, provider: provider, address: address, enhancer: enhancer)
    }

    func save(_ request: PageAIRequest, key: String) throws {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if request.provider == .custom { _ = try request.endpoint() }
        if !key.isEmpty || request.provider == .replicate && (try? request.readKey()) == nil {
            guard !key.isEmpty else { throw PageAIError("请输入 Replicate API Key。") }
            try request.saveKey(key)
        }
        if request.provider == .custom { UserDefaults.standard.set(request.address, forKey: addressKey(request.operation)) }
        reset(request.operation)
        message = "已保存 API 设置。"
    }

    func approved(_ request: PageAIRequest) -> Bool {
        request.provider == .local || UserDefaults.standard.stringArray(forKey: "aiApprovedServices")?.contains(request.account) == true
    }

    func approve(_ request: PageAIRequest) {
        var services = UserDefaults.standard.stringArray(forKey: "aiApprovedServices") ?? []
        if !services.contains(request.account) { services.append(request.account) }
        UserDefaults.standard.set(services, forKey: "aiApprovedServices")
    }

    func hasPreview(volume: UUID, pages: [Int]) -> Bool {
        let selection = selectedImages
        return pages.contains { selection[AIPageLocation(volume: volume, page: $0)] != nil }
    }

    func process(_ request: PageAIRequest, volume: Volume, pages: [Int]) {
        guard isEnabled(request.operation) else { return }
        cancel()
        let id = UUID()
        jobID = id
        message = nil
        localError = false
        working = request.operation
        job = Task {
            defer {
                if jobID == id { job = nil; jobID = nil; working = nil }
            }
            do {
                var result = [AIPageLocation: CGImage]()
                var combined = [AIPageLocation: CombinedColor]()
                for page in pages {
                    let location = AIPageLocation(volume: volume.id, page: page)
                    let input = request.operation == .colorize && enhanceEnabled ? enhanced[location] : nil
                    let image = try await render(request, volume: volume, page: page, input: input)
                    if let input { combined[location] = CombinedColor(input: input, output: image) }
                    else { result[location] = image }
                }
                try Task.checkCancellation()
                guard jobID == id else { return }
                if request.operation == .colorize {
                    colored.merge(result) { _, new in new }
                    combinedColors.merge(combined) { _, new in new }
                } else {
                    enhanced.merge(result) { _, new in new }
                    if runsLocally(.colorize) { retry += 1 }
                }
                showOriginal = false
                revision += 1
            } catch {
                if !Task.isCancelled && jobID == id { message = error.localizedDescription }
            }
        }
    }

    func processLocally(volume: Volume, pages: [Int], nearby: [Int]) async {
        let generation = cacheGeneration
        defer { if !Task.isCancelled && generation == cacheGeneration { automaticWork = nil } }
        if runsLocally(.enhance) {
            automaticWork = .enhance
            let start = ContinuousClock.now
            do {
                if try await enhance(request(.enhance), volume: volume, pages: pages) {
                    lastEnhancementDuration = start.duration(to: .now)
                }
            } catch { recordLocalError(error, generation: generation) }
        }
        guard !Task.isCancelled, generation == cacheGeneration else { return }
        if runsLocally(.colorize) {
            automaticWork = .colorize
            do {
                try await colorize(request(.colorize), volume: volume, pages: pages)
            } catch { recordLocalError(error, generation: generation) }
        }
        guard !Task.isCancelled, generation == cacheGeneration else { return }
        automaticWork = nil
        if runsLocally(.enhance), let duration = lastEnhancementDuration, duration < .seconds(1.25) {
            _ = try? await enhance(request(.enhance), volume: volume, pages: nearby)
        }
    }

    private func recordLocalError(_ error: Error, generation: Int) {
        guard !Task.isCancelled, generation == cacheGeneration else { return }
        localError = true
        message = error.localizedDescription
    }

    private func colorize(_ request: PageAIRequest, volume: Volume, pages: [Int]) async throws {
        let generation = cacheGeneration
        var solo = [AIPageLocation: CGImage]()
        var combined = [AIPageLocation: CombinedColor]()
        for page in pages {
            let location = AIPageLocation(volume: volume.id, page: page)
            if enhanceEnabled, let input = enhanced[location] {
                if combinedColors[location]?.input !== input {
                    let result = try await render(request, volume: volume, page: page, input: input)
                    combined[location] = CombinedColor(input: input, output: result)
                }
            } else if colored[location] == nil {
                solo[location] = try await render(request, volume: volume, page: page)
            }
        }
        try Task.checkCancellation()
        guard generation == cacheGeneration, !solo.isEmpty || !combined.isEmpty else { return }
        colored.merge(solo) { _, new in new }
        combinedColors.merge(combined) { _, new in new }
        revision += 1
    }

    private func enhance(_ request: PageAIRequest, volume: Volume, pages: [Int]) async throws -> Bool {
        let generation = cacheGeneration
        var result = [AIPageLocation: CGImage]()
        for page in pages {
            let location = AIPageLocation(volume: volume.id, page: page)
            if enhanced[location] == nil { result[location] = try await render(request, volume: volume, page: page) }
        }
        try Task.checkCancellation()
        guard generation == cacheGeneration, !result.isEmpty else { return false }
        enhanced.merge(result) { _, new in new }
        revision += 1
        return true
    }

    func pageChanged(volume: UUID, keep: Set<Int>) {
        cancel()
        automaticWork = nil
        localError = false
        message = nil
        showOriginal = false
        enhanced = enhanced.filter { $0.key.volume == volume && keep.contains($0.key.page) }
        colored = colored.filter { $0.key.volume == volume && keep.contains($0.key.page) }
        combinedColors = combinedColors.filter { $0.key.volume == volume && keep.contains($0.key.page) }
        revision += 1
    }

    func cancel() {
        job?.cancel()
        job = nil
        jobID = nil
        working = nil
    }

    func clearCache() async {
        cacheGeneration += 1
        cancel()
        colored.removeAll()
        combinedColors.removeAll()
        enhanced.removeAll()
        revision += 1
        do {
            try await PageAIEngine.shared.clearPages()
            message = "已清除处理结果缓存。"
        } catch { message = error.localizedDescription }
    }

    private func reset(_ operation: PageAIOperation) {
        cancel()
        cacheGeneration += 1
        retry += 1
        message = nil
        localError = false
        automaticWork = nil
        combinedColors.removeAll()
        if operation == .enhance {
            enhanced.removeAll()
            lastEnhancementDuration = nil
        } else { colored.removeAll() }
        revision += 1
    }

    private func render(_ request: PageAIRequest, volume: Volume, page: Int, input: CGImage? = nil) async throws -> CGImage {
        if let input { return try await PageAIEngine.shared.run(request, image: input) }
        let limit = PageAIEngine.inputPixels(for: request)
        let source = try await PageCache.shared.image(volume, page: page, pixels: limit)
        return try await PageAIEngine.shared.run(request, image: source)
    }

    private func addressKey(_ operation: PageAIOperation) -> String { "aiServiceAddress." + operation.rawValue }
}

struct ReaderAIPanel: View {
    @Bindable var state: ReaderAIState
    let canProcess: Bool
    let hasPreview: Bool
    let bookID: UUID
    let startPreload: (BookAIPlan.Mode) -> Void
    let clearPreload: () throws -> Void
    let process: (PageAIOperation) -> Void
    let setEnabled: (PageAIOperation, Bool) -> Void
    let selectProvider: (PageAIOperation, PageAIProvider) -> Void
    let selectEnhancer: (PageAIEnhancer) -> Void
    private let preload = BookAIPreload.shared
    @State private var preloadMode = BookAIPlan.Mode.enhance
    @State private var settings: PageAIOperation?
    @State private var address = ""
    @State private var key = ""
    @State private var hasKey = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                preloadControls
                Divider()
                Toggle("画质增强", isOn: enabled(.enhance)).toggleStyle(.switch).miFont(13, .medium)
                Picker("处理方式", selection: Binding(get: { state.enhanceProvider }, set: { selectProvider(.enhance, $0) })) {
                    ForEach(PageAIProvider.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if state.enhanceProvider == .local {
                    Picker("本机模型", selection: Binding(get: { state.enhancer }, set: selectEnhancer)) {
                        ForEach(PageAIEnhancer.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .preferenceReveal()
                } else {
                    remoteButtons(.enhance, title: "增强当前页")
                        .preferenceReveal()
                }
                Divider()
                Toggle("AI 上色", isOn: enabled(.colorize)).toggleStyle(.switch).miFont(13, .medium)
                Picker("处理方式", selection: Binding(get: { state.colorProvider }, set: { selectProvider(.colorize, $0) })) {
                    Text(PageAIProvider.local.title).tag(PageAIProvider.local)
                    Text(PageAIProvider.custom.title).tag(PageAIProvider.custom)
                }
                if state.colorProvider != .local {
                    remoteButtons(.colorize, title: "为当前页上色")
                        .preferenceReveal()
                }
                if let settings { apiSettings(settings).id(settings).preferenceReveal() }
                if let operation = state.working ?? state.automaticWork {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(operation.title).miFont(12)
                        Spacer()
                        if state.working != nil { Button("取消") { state.cancel() } }
                    }
                }
                if let message = state.message {
                    Text(message).miFont(12).foregroundStyle(.secondary)
                    if state.localError && state.hasLocalWork && state.automaticWork == nil {
                        Button("重试本机处理") { state.message = nil; state.localError = false; state.retry += 1 }
                    }
                }
                Divider()
                HStack {
                    Button(state.showOriginal ? "显示 AI 结果" : "查看原图") { state.showOriginal.toggle() }
                        .disabled(!hasPreview)
                    Spacer()
                    Button("清除结果缓存") {
                        Task {
                            do { try clearPreload(); await state.clearCache() }
                            catch { state.message = error.localizedDescription }
                        }
                    }
                    .disabled(state.working != nil || state.automaticWork != nil || preload.running)
                }
            }
            .animatePreferenceReveal(state.enhanceProvider)
            .animatePreferenceReveal(state.colorProvider)
            .animatePreferenceReveal(settings)
            .padding(.vertical, 3)
        }
        .buttonStyle(.glassCapsule)
        .scrollBounceBehavior(.basedOnSize)
        .onChange(of: state.enhanceProvider) { settings = nil }
        .onChange(of: state.colorProvider) { settings = nil }
    }

    private var preloadControls: some View {
        let current = preload.progress.flatMap { $0.book == bookID ? $0 : nil }
        let running = preload.isRunning(for: bookID)
        return VStack(alignment: .leading, spacing: 8) {
            Text("全本预加载").miFont(13, .semibold)
            ReaderSegments(label: "全本预加载", selection: $preloadMode,
                           options: BookAIPlan.Mode.allCases.map { ($0, $0.rawValue) })
                .disabled(running)
            if let current {
                ProgressView(value: Double(current.completed), total: Double(current.total))
                    .accessibilityLabel("全本预加载进度")
                HStack {
                    Text("已完成 \(current.completed) / \(current.total) 页").monospacedDigit()
                    Spacer()
                    if running { Button("停止预加载") { preload.stop() } }
                }.miFont(12)
                if let error = current.error {
                    Text(error).miFont(12).foregroundStyle(.secondary)
                } else if current.stopped {
                    Text("预加载已停止，已完成的页面已保留。").miFont(12).foregroundStyle(.secondary)
                }
            }
            if !running {
                Button("开始预加载") { startPreload(preloadMode) }
                    .buttonStyle(.glassCapsuleProminent)
                    .disabled(preload.running || state.working != nil)
                if preload.running {
                    Text("正在预加载另一本漫画。").miFont(12).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func enabled(_ operation: PageAIOperation) -> Binding<Bool> {
        Binding(get: { state.isEnabled(operation) }, set: { setEnabled(operation, $0) })
    }

    private func remoteButtons(_ operation: PageAIOperation, title: String) -> some View {
        HStack {
            Button(title) { process(operation) }.disabled(!state.isEnabled(operation) || !canProcess || state.working != nil || preload.isRunning(for: bookID))
            Button(settings == operation ? "收起 API 设置" : "配置 API") {
                if settings == operation { settings = nil; return }
                let request = state.request(operation)
                address = request.address
                key = ""
                hasKey = (try? request.readKey()) != nil
                settings = operation
            }
        }
    }

    private func apiSettings(_ operation: PageAIOperation) -> some View {
        let provider = state.request(operation).provider
        return VStack(alignment: .leading, spacing: 7) {
            Text(operation.title + " API").miFont(12, .semibold)
            if provider == .custom {
                TextField("服务地址", text: $address)
                Text("POST JSON。operation 为 \(operation.rawValue)，image 为 Base64 PNG。返回单张图片，密钥通过 Bearer 传送。")
                    .miFont(11).foregroundStyle(.secondary)
            }
            SecureField(hasKey ? "API Key 已保存" : "API Key", text: $key)
            HStack {
                Button("保存") {
                    do {
                        try state.save(PageAIRequest(operation: operation, provider: provider,
                                                     address: provider == .custom ? address.trimmingCharacters(in: .whitespacesAndNewlines) : ""), key: key)
                        key = ""
                        settings = nil
                    } catch { state.message = error.localizedDescription }
                }
                if hasKey {
                    Button("移除密钥") {
                        do { try state.request(operation).saveKey(""); hasKey = false }
                        catch { state.message = error.localizedDescription }
                    }
                }
            }
        }.padding(10).background(.primary.opacity(0.06), in: .rect(cornerRadius: 12))
    }
}

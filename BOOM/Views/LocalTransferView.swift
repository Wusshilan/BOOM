import SwiftUI
import CoreImage.CIFilterBuiltins

struct LocalTransferView: View {
    @Environment(Library.self) private var store
    @State private var transfer: LocalTransfer?
    @State private var session: UUID?
    @State private var links = [URL]()
    @State private var selectedLink: URL?
    @State private var files = [URL]()
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PanelTitle("局域网传书")
            if let problem {
                Text(problem).miFont(13).foregroundStyle(.secondary)
                Button("重试", action: start).buttonStyle(.glassCapsule)
            } else if links.isEmpty {
                ProgressView("正在开启传书…").controlSize(.small)
            } else if let link = selectedLink {
                HStack(alignment: .center, spacing: 20) {
                    TransferQRCode(link: link)
                    VStack(alignment: .leading, spacing: 9) {
                        Text("用同一网络里的手机扫码，或在浏览器打开下方地址。")
                            .miFont(13).foregroundStyle(.secondary)
                        if links.count > 1 {
                            Picker("网络地址", selection: $selectedLink) {
                                ForEach(links, id: \.self) { address in
                                    Text(address.host ?? address.absoluteString).tag(Optional(address))
                                }
                            }.fixedSize()
                        }
                        Text(link.absoluteString).font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                        Button("复制链接") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(link.absoluteString, forType: .string)
                        }.buttonStyle(.glassCapsule)
                    }
                }
            }
            Divider()
            Text(files.isEmpty ? "等待接收漫画" : "已接收 \(files.count) 个文件" as LocalizedStringKey)
                .miFont(13, .semibold)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(files, id: \.self) { file in
                        Label(file.lastPathComponent, systemImage: "doc").miFont(12).lineLimit(1)
                            .help(file.lastPathComponent)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Text("单个文件最大 4 GB。关闭窗口会停止接收。")
                    .miFont(11).foregroundStyle(.secondary)
                Spacer()
                Button("继续导入") {
                    let received = files
                    stop(keeping: Set(received))
                    store.scan(received, receivedLocally: true)
                }
                .buttonStyle(.glassCapsuleProminent)
                .disabled(files.isEmpty || store.busy)
            }
        }
        .onAppear(perform: start)
        .onDisappear { stop() }
    }

    private func start() {
        stop(keeping: Set(files))
        problem = nil
        links.removeAll()
        selectedLink = nil
        let id = UUID()
        session = id
        do {
            transfer = try LocalTransfer(root: store.directory.appending(path: "LAN Imports", directoryHint: .isDirectory)) { event in
                Task { @MainActor in
                    guard session == id else { return }
                    switch event {
                    case .ready(let addresses):
                        links = addresses
                        selectedLink = addresses.first
                    case .received(let file): files.append(file)
                    case .failed(let error):
                        stop(keeping: Set(files))
                        problem = error
                    }
                }
            }
        } catch {
            problem = error.localizedDescription
        }
    }

    private func stop(keeping filesToKeep: Set<URL> = []) {
        session = nil
        transfer?.stop(keeping: filesToKeep)
        transfer = nil
        if filesToKeep.isEmpty {
            // Also clear files from earlier listeners kept across a retry.
            for file in files { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        }
        files = files.filter { filesToKeep.contains($0) }
    }
}

private struct TransferQRCode: View {
    private static let context = CIContext()
    private let image: CGImage?

    init(link: URL) {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(link.absoluteString.utf8)
        filter.correctionLevel = "M"
        if let output = filter.outputImage {
            image = Self.context.createCGImage(output, from: output.extent)
        } else {
            image = nil
        }
    }

    var body: some View {
        if let image {
            Image(decorative: image, scale: 1)
                .interpolation(.none)
                .resizable()
                .frame(width: 128, height: 128)
                .padding(16)
                .background(.white, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityLabel("局域网传书二维码")
        }
    }
}

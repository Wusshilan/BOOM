import SwiftUI

enum AboutPage: String, CaseIterable {
    case changes = "更新日志"
    case terms = "软件使用条款"
    case privacy = "隐私政策"
    case licenses = "第三方许可"
    case support = "赞赏"

    var symbol: String {
        switch self {
        case .changes: "clock.arrow.circlepath"
        case .terms: "doc.text"
        case .privacy: "hand.raised"
        case .licenses: "doc.badge.gearshape"
        case .support: "heart"
        }
    }
}

struct AboutDetail: View {
    let page: AboutPage

    var body: some View {
        switch page {
        case .changes: changes
        case .terms: AboutDocument(resource: "TermsOfUse")
        case .privacy: AboutDocument(resource: "PrivacyPolicy")
        case .licenses:
            AboutDocument(resource: "EnhancementModelNotices")
            Divider()
            Text("Space Mono Regular").miFont(14, .semibold)
            AboutDocument(resource: "SpaceMono-OFL")
        case .support: SupportPage()
        }
    }

    @ViewBuilder private var changes: some View {
        changeGroup("Version 0.2.4", ReleaseNotes.version024Features, heading: "新增")
        changeGroup("Version 0.2.4", ReleaseNotes.version024Fixes, heading: "修复")
        changeGroup("Version 0.2.3", ReleaseNotes.version023Features, heading: "新增")
        changeGroup("Version 0.2.3", ReleaseNotes.version023Fixes, heading: "修复")
        changeGroup("Version 0.2.2 (2)", ReleaseNotes.version022Revision2, heading: "改进")
        changeGroup("Version 0.2.2", ReleaseNotes.version022Features, heading: "新增")
        changeGroup("Version 0.2.2", ReleaseNotes.version022Fixes, heading: "修复")
        changeGroup("Version 0.2.1", ReleaseNotes.version021)
        changeGroup("Version 0.2.0", ReleaseNotes.version020)
        changeGroup("Version 0.1.8", ReleaseNotes.version018)
        changeGroup("Version 0.1.7", ReleaseNotes.version017)
        changeGroup("Version 0.1.6", [
            "改进阅读器的缩放和交互。",
            "新增 GitHub 和小红书个人主页链接。",
        ])
        changeGroup("Version 0.1", [
            "支持拖入本地漫画，按作品和分卷整理书库。",
            "支持单页、双页和竖向滚动阅读，以及仿真翻页。",
            "在首页查看续读位置、阅读历史、统计和热力图。",
            "支持通过 WebDAV 导入漫画和同步书库。",
            "新增「关于」页，显示版本和联系方式。",
        ])
    }

    private func changeGroup(_ version: String, _ entries: [String], heading: String? = nil) -> some View {
        PreferenceGroup(heading.map { "\(version) · \(AppText.string($0))" } ?? version) {
            ForEach(entries, id: \.self) { entry in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("•").accessibilityHidden(true)
                    Text(LocalizedStringKey(entry)).fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(.secondary)
            }
        }
    }
}

private struct AboutDocument: View {
    let resource: String

    var body: some View {
        if let url = Bundle.main.url(forResource: resource, withExtension: "txt"),
           let document = try? String(contentsOf: url, encoding: .utf8) {
            Text(verbatim: document.trimmingCharacters(in: .whitespacesAndNewlines))
                .lineSpacing(5)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text("暂时无法载入此说明。").foregroundStyle(.secondary)
        }
    }
}

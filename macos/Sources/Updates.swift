import SwiftUI

/// A release can contain other platforms. Construct the download link only
/// after matching both GitHub URLs against the exact tag and asset name.
struct MacRelease: Equatable {
    private struct Record: Decodable {
        struct Asset: Decodable {
            let name: String
            let browserDownloadUrl: String
        }
        let tagName: String
        let htmlUrl: String
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
    }

    static let project = URL(string: "https://github.com/uncat2310/CatViewer/releases")!
    let tagName: String
    let htmlUrl: URL
    let downloadURL: URL

    static func newest(in data: Data) throws -> MacRelease? {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        var best: (version: SemVer, release: MacRelease)?
        for record in try decoder.decode([Record].self, from: data) where !record.draft && !record.prerelease {
            let tag = record.tagName
            let digits = tag.first == "v" || tag.first == "V" ? String(tag.dropFirst()) : tag
            guard digits.utf8.count <= 32, digits.utf8.allSatisfy({ (48...57).contains($0) || $0 == 46 }),
                let version = SemVer.parse(digits),
                record.htmlUrl == "\(project.absoluteString)/tag/\(tag)", let page = URL(string: record.htmlUrl)
            else { continue }
            if let best, version <= best.version { continue }
            var selected: URL?
            for asset in record.assets {
                let name = asset.name
                let lower = name.lowercased()
                guard lower.hasSuffix(".dmg") || lower.hasSuffix(".zip"),
                    ["catviewer-macos", "catviewer-macos-universal"].contains(String(lower.dropLast(4))),
                    asset.browserDownloadUrl == "\(project.absoluteString)/download/\(tag)/\(name)",
                    let url = URL(string: asset.browserDownloadUrl)
                else { continue }
                selected = url
                if lower.hasSuffix(".dmg") { break }
            }
            if let selected {
                best = (version, MacRelease(tagName: tag, htmlUrl: page, downloadURL: selected))
            }
        }
        return best?.release
    }
}

@MainActor @Observable
final class UpdateCheck {
    private(set) var checking = false
    private(set) var status: String?
    private(set) var available: MacRelease?
    private(set) var downloadHelp: String?
    private var lastSuccess: ContinuousClock.Instant?
    private var requestedManually = false
    private static let releases = URL(string: "https://api.github.com/repos/uncat2310/CatViewer/releases?per_page=50")!

    func run(network: NetworkClient, manual: Bool = true) async {
        let userAgent = "CatViewer-macOS/\(AppUpdater.currentVersion)"
        await check(manual: manual) {
            try await network.fetchGitHubJSON(Self.releases, userAgent: userAgent)
        } fallback: {
            let redirected = try await network.resolveLatestReleaseRedirect(
                AppUpdater.releasesPageURL, userAgent: userAgent)
            guard AppUpdater.isAllowedGitHubURL(redirected) else { return nil }
            let parts = redirected.pathComponents.filter { $0 != "/" }
            guard let index = parts.firstIndex(of: "tag"), index + 1 < parts.count else { return nil }
            let tag = parts[index + 1].trimmingCharacters(in: .whitespacesAndNewlines)
            guard redirected.absoluteString == "\(MacRelease.project.absoluteString)/tag/\(tag)",
                SemVer.parse(tag) != nil
            else { return nil }
            return tag
        }
    }

    func check(
        manual: Bool, fetch: () async throws -> Data,
        fallback: (() async throws -> String?)? = nil
    ) async {
        if checking {
            requestedManually = requestedManually || manual
            return
        }
        if let lastSuccess, lastSuccess.duration(to: .now) < .seconds(manual ? 5 : 1800) { return }
        checking = true
        requestedManually = manual
        defer { checking = false }
        do {
            let data = try await fetch()
            try Task.checkCancellation()
            let newest = try MacRelease.newest(in: data)
            lastSuccess = .now
            downloadHelp = nil
            if let newest, AppUpdater.isNewer(current: AppUpdater.currentVersion, latest: newest.tagName) {
                available = newest
                status = "可更新至 \(newest.tagName)"
            } else {
                available = nil
                status = newest == nil ? "近期发布中没有 macOS 安装包。" : "已是最新版本。"
            }
        } catch {
            if !error.isCancellationError, let fallback, let tag = try? await fallback() {
                lastSuccess = .now
                if AppUpdater.isNewer(current: AppUpdater.currentVersion, latest: tag) {
                    status = "发现新版本 \(tag)"
                    downloadHelp = "GitHub API 暂时受限，请前往发布页确认并下载 macOS 安装包。"
                } else {
                    available = nil
                    downloadHelp = nil
                    status = "已是最新版本。"
                }
                return
            }
            guard requestedManually, !error.isCancellationError else { return }
            status = available.map { "上次发现 \($0.tagName)" } ?? "检查更新失败，请稍后重试。"
            downloadHelp = available == nil ? nil : "暂时无法刷新，可从上次的发布说明查看安装包。"
        }
    }

    // Hand off to the user's browser. The app never runs a downloaded binary.
    @discardableResult
    func download(open: @MainActor (URL) -> Bool = { NSWorkspace.shared.open($0) }) -> Bool {
        guard let release = available else { return false }
        guard open(release.downloadURL) else {
            downloadHelp = "无法打开浏览器，请从「发布说明」下载安装包。"
            return false
        }
        downloadHelp =
            release.downloadURL.pathExtension.lowercased() == "dmg"
            ? "下载后退出 CatViewer，打开磁盘映像，将新版拖入「应用程序」。"
            : "下载后退出 CatViewer，解压安装包，将新版拖入「应用程序」。"
        return true
    }
}

struct GeneralSettings: View {
    @Environment(MacModel.self) private var model
    @AppStorage("listMode") private var listMode = false
    @State private var reset = false

    var body: some View {
        @Bindable var model = model
        SettingsContent {
            SettingsSection(title: "外观与浏览") {
                SettingsMenu("外观", selection: $model.preferences.appearance, label: \.label).row
                SettingsDivider()
                SettingsMenu("画廊布局", values: [false, true], selection: $listMode) { $0 ? "列表" : "网格" }.row
                SettingsDivider()
                SettingsMenu("浏览方式", values: [true, false], selection: $model.preferences.continuousScroll) {
                    $0 ? "连续滚动" : "分页"
                }.row
            }

            SettingsSection(title: "软件更新") {
                SettingsRow {
                    LabeledContent {
                        Button(model.updates.checking ? "检查中…" : "检查更新") {
                            Task { await model.updates.run(network: model.network) }
                        }.disabled(model.updates.checking)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("CatViewer \(AppUpdater.currentVersion)")
                                .monospacedDigit()
                            if let status = model.updates.status {
                                Text(status)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if model.updates.status != nil || model.updates.downloadHelp != nil {
                    SettingsDivider()
                    SettingsRow {
                        HStack(spacing: 10) {
                            Text(model.updates.downloadHelp ?? "查看 GitHub 最新发布记录")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            if let release = model.updates.available {
                                Link("发布说明", destination: release.htmlUrl)
                                Button("下载 \(release.downloadURL.pathExtension.uppercased())") {
                                    _ = model.updates.download()
                                }
                                .buttonStyle(.borderedProminent)
                                .help("使用默认浏览器下载 macOS 安装包")
                            } else {
                                Link("所有版本", destination: MacRelease.project)
                            }
                        }
                    }
                }
                SettingsDivider()
                SettingsRow {
                    SettingsSwitch(title: "启动时检查更新", enabled: $model.preferences.autoCheckUpdates)
                }
            }

            SettingsSection {
                SettingsRow {
                    LabeledContent("项目主页") {
                        Link("GitHub", destination: URL(string: "https://github.com/uncat2310/CatViewer")!)
                    }
                }
                SettingsDivider()
                SettingsRow {
                    LabeledContent("默认偏好") {
                        Button("恢复推荐设置…") { reset = true }
                    }
                }
            }
        }.alert("恢复推荐设置？", isPresented: $reset) {
            Button("取消", role: .cancel) {}
            Button("恢复") { model.preferences = model.preferences.resettingRecommended() }
        } message: {
            Text("将恢复阅读、浏览、下载和缓存设置。保留账号、站点、代理、画廊布局和书库。")
        }
    }
}

struct UpdateMenuItem: View {
    @Environment(\.openSettings) private var openSettings
    let model: MacModel
    var body: some View {
        Button(model.updates.available.map { "下载 \($0.tagName)…" } ?? "检查更新…") {
            if model.updates.available != nil && model.updates.download() { return }
            model.settingsPane = .general
            openSettings()
            if model.updates.available == nil {
                Task { await model.updates.run(network: model.network) }
            }
        }
    }
}

import Sparkle
import SwiftUI

enum MacUpdatePolicy {
    static let releases = URL(string: "https://github.com/uncat2310/CatViewer/releases")!

    enum Presentation {
        case install, explainLocation, dismiss
    }

    static func isCloudApplication(_ url: URL) -> Bool {
        let app = url.resolvingSymlinksInPath()
        return (try? app.resourceValues(forKeys: [.isUbiquitousItemKey]).isUbiquitousItem) == true
    }

    static func presentation(
        inCloud: Bool, build: String, manual: Bool, defaults: UserDefaults = .standard
    ) -> Presentation {
        // A writable iCloud app can still fail the final rename after Sparkle quits the host.
        guard inCloud else { return .install }
        let key = "updates.lastCloudLocationNotice"
        if !manual && defaults.string(forKey: key) == build { return .dismiss }
        defaults.set(build, forKey: key)
        return .explainLocation
    }

    static func accepts(url: URL?, version: String) -> Bool {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard version.utf8.count <= 32, parts.count == 3,
            parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } && Int($0) != nil })
        else { return false }
        return url?.absoluteString == "\(releases.absoluteString)/download/v\(version)/CatViewer-macOS-Universal.dmg"
    }
}

@MainActor
final class UpdateDriver: SPUStandardUserDriver {
    private var confirmed = false

    override func showUpdateFound(
        with appcastItem: SUAppcastItem, state: SPUUserUpdateState,
        reply: @escaping (SPUUserUpdateChoice) -> Void
    ) {
        confirmed = false
        let app = Bundle.main.bundleURL
        let presentation = MacUpdatePolicy.presentation(
            inCloud: MacUpdatePolicy.isCloudApplication(app),
            build: appcastItem.versionString, manual: state.userInitiated)
        guard presentation == .install else {
            // Dismiss rather than skip so moving the app immediately enables this same update.
            reply(.dismiss)
            if presentation == .explainLocation {
                let version = appcastItem.displayVersionString
                DispatchQueue.main.async {
                    let alert = NSAlert()
                    alert.messageText = "请将 CatViewer 移到「应用程序」后更新"
                    alert.informativeText =
                        "发现版本 \(version)。当前应用由 iCloud 同步，更新时可能无法替换。请退出 CatViewer，"
                        + "将应用移到「应用程序」，再从新位置打开并选择「检查更新」。桌面上可以保留替身。"
                    alert.addButton(withTitle: "在访达中显示")
                    alert.addButton(withTitle: "稍后")
                    if alert.runModal() == .alertFirstButtonReturn {
                        NSWorkspace.shared.activateFileViewerSelecting([app])
                    }
                }
            }
            return
        }
        super.showUpdateFound(with: appcastItem, state: state) { [weak self] choice in
            self?.confirmed = choice == .install
            reply(choice)
        }
    }

    override func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        // Only bypass the second prompt for a download explicitly approved in this session.
        guard confirmed else {
            super.showReady(toInstallAndRelaunch: reply)
            return
        }
        confirmed = false
        reply(.install)
    }
}

@MainActor
final class UpdateCheck: NSObject, SPUUpdaterDelegate {
    private lazy var updater = SPUUpdater(
        hostBundle: .main, applicationBundle: .main,
        userDriver: UpdateDriver(hostBundle: .main, delegate: nil), delegate: self)
    private var started = false

    func run(manual: Bool = true) {
        if !started {
            do {
                try updater.start()
                started = true
            } catch {
                if manual { NSApp.presentError(error) }
                return
            }
        }
        if manual {
            updater.checkForUpdates()
        } else {
            updater.checkForUpdatesInBackground()
        }
    }

    func updater(_ updater: SPUUpdater, shouldProceedWithUpdate item: SUAppcastItem, updateCheck: SPUUpdateCheck)
        throws
    {
        guard MacUpdatePolicy.accepts(url: item.fileURL, version: item.displayVersionString) else {
            throw NSError(
                domain: "CatViewer.Update", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "更新包地址与 CatViewer 的 macOS 正式版不匹配。"])
        }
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
                    LabeledContent("CatViewer \(AppUpdater.currentVersion)") {
                        Button("检查更新…") { model.updates.run() }
                    }
                }
                SettingsDivider()
                SettingsRow {
                    LabeledContent {
                        Link("所有版本", destination: MacUpdatePolicy.releases)
                    } label: {
                        Text("确认安装后将自动更新并重新启动。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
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
    let model: MacModel

    var body: some View {
        Button("检查更新…") { model.updates.run() }
    }
}

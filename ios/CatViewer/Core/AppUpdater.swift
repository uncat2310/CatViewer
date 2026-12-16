import Foundation

struct AppUpdateInfo: Equatable, Sendable {
    let currentVersion: String
    let latestVersion: String
    let hasUpdate: Bool
    let releaseURL: URL
    let releaseNotes: String
    let ipaDownloadURL: URL?
    let ipaSize: Int64
}

struct SemVer: Equatable, Comparable, Sendable {
    let major: Int
    let minor: Int
    let patch: Int
    let prerelease: Bool

    static func parse(_ raw: String) -> SemVer? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.first == "v" || s.first == "V" { s.removeFirst() }
        guard !s.isEmpty else { return nil }
        let dashIdx = s.firstIndex(of: "-")
        let plusIdx = s.firstIndex(of: "+")
        let splitIdx = [dashIdx, plusIdx].compactMap { $0 }.min()
        let core = splitIdx.map { String(s[..<$0]) } ?? s
        let isPre = dashIdx != nil && (plusIdx == nil || dashIdx! < plusIdx!)
        let parts = core.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty && parts.count <= 3 else { return nil }
        guard let major = Int(parts[0]) else { return nil }
        let minor = parts.count > 1 ? (Int(parts[1]) ?? -1) : 0
        let patch = parts.count > 2 ? (Int(parts[2]) ?? -1) : 0
        guard minor >= 0, patch >= 0 else { return nil }
        return SemVer(major: major, minor: minor, patch: patch, prerelease: isPre)
    }

    static func < (lhs: SemVer, rhs: SemVer) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }
        return lhs.prerelease && !rhs.prerelease
    }
}

enum AppUpdater {
    static let currentVersion: String = {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "3.1.15"
    }()

    static let releasesAPIURL = URL(string: "https://api.github.com/repos/uncat2310/CatViewer/releases/latest")!
    static let releasesPageURL = URL(string: "https://github.com/uncat2310/CatViewer/releases/latest")!

    static func isAllowedGitHubURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              (url.port == nil || url.port == 443),
              url.user == nil, url.password == nil,
              let host = url.host?.lowercased()
        else { return false }
        return host == "github.com" || host == "api.github.com" || host.hasSuffix(".githubusercontent.com")
    }

    static func isNewer(current: String, latest: String) -> Bool {
        guard let cur = SemVer.parse(current), let lat = SemVer.parse(latest) else { return false }
        return cur < lat
    }

    static func summary(_ body: String) -> String {
        // Keep installation details and per-asset checksums on the release page.
        let text = body.components(separatedBy: "<details").first ?? ""
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
        let bullets = lines.filter { $0.hasPrefix("- ") || $0.hasPrefix("* ") || $0.hasPrefix("+ ") }
        return (bullets.isEmpty ? lines : bullets).prefix(4).map { line in
            let value = bullets.isEmpty ? line : "• " + line.dropFirst(2)
            return value.count > 56 ? String(value.prefix(55)) + "…" : value
        }.joined(separator: "\n")
    }

    static func checkLatestRelease(network: NetworkClient) async throws -> AppUpdateInfo {
        let userAgent = "CatViewer-iOS/\(currentVersion)"
        do {
            let data = try await network.fetchGitHubJSON(releasesAPIURL, userAgent: userAgent)
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw CatError("解析更新信息失败。")
            }
            var tag = (json["tag_name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            while tag.first == "v" || tag.first == "V" { tag.removeFirst() }
            guard !tag.isEmpty else { throw CatError("未找到有效的版本标签。") }

            let releaseURL = (json["html_url"] as? String)
                .flatMap(URL.init(string:))
                .flatMap { isAllowedGitHubURL($0) ? $0 : nil } ?? releasesPageURL

            var ipaURL: URL?
            var ipaSize: Int64 = 0
            if let assets = json["assets"] as? [[String: Any]] {
                for asset in assets {
                    let name = (asset["name"] as? String ?? "").lowercased()
                    if name.hasSuffix(".ipa"),
                       let dlStr = asset["browser_download_url"] as? String,
                       let dlURL = URL(string: dlStr),
                       isAllowedGitHubURL(dlURL) {
                        ipaURL = dlURL
                        ipaSize = (asset["size"] as? NSNumber)?.int64Value ?? 0
                        break
                    }
                }
            }

            let notes = summary(json["body"] as? String ?? "")
            return AppUpdateInfo(
                currentVersion: currentVersion,
                latestVersion: tag,
                hasUpdate: isNewer(current: currentVersion, latest: tag),
                releaseURL: releaseURL,
                releaseNotes: notes,
                ipaDownloadURL: ipaURL,
                ipaSize: ipaSize
            )
        } catch {
            // Fallback to github.com/releases/latest redirect when api.github.com is rate-limited (HTTP 403/429)
            let redirected = try await network.resolveLatestReleaseRedirect(releasesPageURL, userAgent: userAgent)
            guard isAllowedGitHubURL(redirected) else { throw error }
            let parts = redirected.pathComponents.filter { $0 != "/" }
            guard let tagIdx = parts.firstIndex(of: "tag"), tagIdx + 1 < parts.count else { throw error }
            var tag = parts[tagIdx + 1].trimmingCharacters(in: .whitespacesAndNewlines)
            while tag.first == "v" || tag.first == "V" { tag.removeFirst() }
            guard SemVer.parse(tag) != nil else { throw error }
            return AppUpdateInfo(
                currentVersion: currentVersion,
                latestVersion: tag,
                hasUpdate: isNewer(current: currentVersion, latest: tag),
                releaseURL: redirected,
                releaseNotes: "",
                ipaDownloadURL: nil,
                ipaSize: 0
            )
        }
    }
}

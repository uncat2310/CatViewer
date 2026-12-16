import CryptoKit
import SwiftUI
import WebKit
import XCTest

@testable import CatViewer

final class AccountTests: XCTestCase {
    @MainActor
    private func menus(_ root: NSView) -> [NSPopUpButton] {
        if let button = root as? NSPopUpButton { return [button] }
        return root.subviews.flatMap { menus($0) }
    }

    @MainActor
    func testGeneralSettingsMenusReflectAndPersistSelections() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let original = NSApp.appearance
        defer {
            NSApp.appearance = original
            defaults.removePersistentDomain(forName: suite)
        }
        let store = PreferencesStore(defaults: defaults)
        let model = MacModel(defaults: store)
        let host = NSHostingView(
            rootView: GeneralSettings(model: model).defaultAppStorage(defaults).frame(width: 480))
        let window = NSWindow(
            contentRect: NSRect(x: -3000, y: 0, width: 480, height: 480), styleMask: [.borderless], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderBack(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(200))
        let buttons = menus(host)
        XCTAssertEqual(buttons.count, 3)
        func choose(_ title: String, from current: String) throws {
            let menu = try XCTUnwrap(buttons.first { $0.titleOfSelectedItem == current })
            XCTAssertGreaterThanOrEqual(menu.bounds.width, SettingsMenu.width - 1)
            menu.selectItem(withTitle: title)
            XCTAssertTrue(menu.sendAction(menu.action, to: menu.target))
        }
        try choose("深色", from: "跟随系统")
        try choose("列表", from: "网格")
        try choose("分页", from: "连续滚动")
        XCTAssertEqual(store.load().appearance, .dark)
        XCTAssertTrue(defaults.bool(forKey: "listMode"))
        XCTAssertFalse(store.load().continuousScroll)
        model.preferences = model.preferences.resettingRecommended()
        try await Task.sleep(for: .milliseconds(160))
        XCTAssertEqual(Set(buttons.compactMap(\.titleOfSelectedItem)), ["跟随系统", "列表", "连续滚动"])
    }

    @MainActor
    func testSettingsMenuWidthsAndBinding() async throws {
        var current = ReadingMode.single
        let host = NSHostingView(
            rootView: VStack(alignment: .trailing) {
                SettingsMenu("默认阅读方式", selection: Binding(get: { current }, set: { current = $0 }), label: \.label)
                SettingsMenu("分页显示", selection: .constant(FitMode.screen), label: \.label)
                SettingsMenu("翻页效果", selection: .constant(PageTurnStyle.curl), label: \.label)
                SettingsMenu("在线画质", selection: .constant(PictureQuality.standard), label: \.label)
            }.frame(width: 420, alignment: .trailing))
        let window = NSWindow(
            contentRect: NSRect(x: -3000, y: 0, width: 420, height: 200), styleMask: [.borderless], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderBack(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(150))
        let buttons = menus(host)
        XCTAssertEqual(buttons.count, 4)
        let first = try XCTUnwrap(buttons.first(where: { $0.titleOfSelectedItem == ReadingMode.single.label }))
        let reference = first.convert(first.bounds, to: host)
        XCTAssertGreaterThanOrEqual(reference.width, SettingsMenu.width - 1)
        for button in buttons {
            let frame = button.convert(button.bounds, to: host)
            XCTAssertEqual(frame.minX, reference.minX, accuracy: 1)
            XCTAssertEqual(frame.width, reference.width, accuracy: 1)
        }
        first.selectItem(withTitle: ReadingMode.scroll.label)
        first.sendAction(first.action, to: first.target)
        XCTAssertEqual(current, .scroll)
    }

    func testLoginNavigationOnlyUsesSiteHTTPS() throws {
        XCTAssertTrue(LoginOrigin.allows(LoginOrigin.url))
        XCTAssertEqual(LoginOrigin.url.host, "forums.e-hentai.org")
        for url in [
            "https://e-hentai.org.evil.example/", "http://forums.e-hentai.org/", "https://exhentai.org:8013/",
            "https://user@e-hentai.org/", "file:///tmp/a", "https://e-hentai.org@evil.example",
        ] {
            XCTAssertFalse(LoginOrigin.allows(try XCTUnwrap(URL(string: url))))
        }
    }

    private func cookie(_ name: String, _ value: String, _ domain: String, expires: Date? = nil) throws -> HTTPCookie {
        var fields: [HTTPCookiePropertyKey: Any] = [
            .name: name, .value: value, .domain: domain, .path: "/", .secure: "TRUE",
        ]
        fields[.expires] = expires
        return try XCTUnwrap(HTTPCookie(properties: fields))
    }

    func testLoginIgnoresExpiredSessionFieldsAndUnrelatedSiteData() throws {
        let now = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
        let member = try cookie("ipb_member_id", "12", ".e-hentai.org")
        let hash = try cookie(
            "ipb_pass_hash", "fixtureOnly", "forums.e-hentai.org", expires: now.addingTimeInterval(60))
        let expired = try cookie("igneous", "old", "exhentai.org", expires: now)
        let unrelated = try cookie("sk", "wrongDomain", "e-hentai.org.example.com")
        let fields = [member, hash, expired, unrelated]
        let account = try XCTUnwrap(LoginOrigin.session(fields, now: now))
        XCTAssertEqual(account, Session(member: "12", hash: "fixtureOnly"))
        XCTAssertNil(LoginOrigin.session(fields, now: now.addingTimeInterval(61)))
    }

    @MainActor
    func testWebLoginReadsItsOwnTemporaryStoreAndRejectsUnrelatedDomains() async throws {
        let container = WKWebsiteDataStore.nonPersistent()
        defer { withExtendedLifetime(container) {} }
        let store = container.httpCookieStore
        let member = try cookie("ipb_member_id", "12", ".e-hentai.org")
        let hash = try cookie("ipb_pass_hash", "fixtureOnly", "forums.e-hentai.org")
        let privatePass = try cookie("igneous", "fixtureOnly", "exhentai.org")
        XCTAssertNil(LoginOrigin.session([member, try cookie("ipb_pass_hash", "fixtureOnly", "other.example")]))
        XCTAssertFalse(
            try XCTUnwrap(LoginOrigin.session([member, hash, try cookie("igneous", "fixtureOnly", "e-hentai.org")]))
                .privateReady)
        for item in [member, hash, privatePass] { await store.setCookie(item) }
        let saved = await store.allCookies()
        let session = try XCTUnwrap(LoginOrigin.session(saved))
        XCTAssertTrue(session.connected)
        XCTAssertTrue(session.privateReady)
        XCTAssertNil(session.cookieHeader(for: try XCTUnwrap(URL(string: "https://example.com/"))))
        let second = WKWebsiteDataStore.nonPersistent()
        defer { withExtendedLifetime(second) {} }
        let fresh = await second.httpCookieStore.allCookies()
        XCTAssertNil(LoginOrigin.session(fresh))
    }

    @MainActor
    func testLoginObservesCompleteSessionAndClearsOnlyItsProfileOnClose() async throws {
        let domain = ".e-hentai.org"
        let member = try cookie("ipb_member_id", "12", domain)
        let hash = try cookie("ipb_pass_hash", "fixtureOnly", domain)
        let identifier = UUID()
        let profile = try await LoginProfile.prepare(proxy: "", identifier: identifier)
        XCTAssertTrue(profile.isPersistent)
        let login = SiteLogin()
        let webView = login.attach(profile)
        XCTAssertTrue(webView.configuration.websiteDataStore === profile)
        await profile.httpCookieStore.setCookie(member)
        XCTAssertNil(login.candidate)
        await profile.httpCookieStore.setCookie(hash)
        for _ in 0..<100 where login.candidate == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(login.candidate, Session(member: "12", hash: "fixtureOnly"))
        login.stop()
        XCTAssertNil(login.view)
        XCTAssertNil(login.candidate)
        let another = try await LoginProfile.prepare(proxy: "", identifier: identifier)
        let remaining = await another.httpCookieStore.allCookies()
        XCTAssertTrue(remaining.isEmpty)
    }

    func testLoginRejectsAmbiguousAccountAndHeaderSeparators() throws {
        let first = try cookie("ipb_member_id", "12", ".e-hentai.org")
        let second = try cookie("ipb_member_id", "13", "forums.e-hentai.org")
        let hash = try cookie("ipb_pass_hash", "fixtureOnly", ".e-hentai.org")
        XCTAssertNil(LoginOrigin.session([first, second, hash]))
        XCTAssertNil(LoginOrigin.session([second, hash, first]))
        XCTAssertNil(
            LoginOrigin.session([first, try cookie("ipb_pass_hash", "fixtureOnly;sk=extra123", ".e-hentai.org")]))
    }

    func testLoginIgnoresGuestPlaceholdersAndPrefersPublicSiteAccessKey() throws {
        let guestMember = try cookie("ipb_member_id", "0", "forums.e-hentai.org")
        let deletedHash = try cookie("ipb_pass_hash", "deleted", "forums.e-hentai.org")
        let realMember = try cookie("ipb_member_id", "12", ".e-hentai.org")
        let realHash = try cookie("ipb_pass_hash", "fixtureOnly", ".e-hentai.org")
        let mysteryPass = try cookie("igneous", "mystery", "exhentai.org")
        let forumKey = try cookie("sk", "forumKey123", "forums.e-hentai.org")
        let publicKey = try cookie("sk", "publicKey456", ".e-hentai.org")
        let parsed = try XCTUnwrap(
            LoginOrigin.session([guestMember, deletedHash, realMember, realHash, mysteryPass, forumKey, publicKey]))
        XCTAssertEqual(parsed, Session(member: "12", hash: "fixtureOnly", pass: "", accessKey: "publicKey456"))
    }

    func testStoredSessionScopesFavoritesToEachSiteAndKeepsSortAndFolder() throws {
        let account = Session(member: "12", hash: "fixtureOnly", pass: "approved", accessKey: "sample")
        let restored = try JSONDecoder().decode(Session.self, from: JSONEncoder().encode(account))
        XCTAssertEqual(restored, account)
        for site in Site.allCases {
            for posted in [false, true] {
                let url = CatalogRequest(site: site, channel: .cloud, folder: 5, sortByPosted: posted).url()
                XCTAssertEqual(url.host, site.host)
                XCTAssertEqual(url.path, "/favorites.php")
                XCTAssertEqual(url.queryValue(for: "inline_set"), posted ? "fs_p" : "fs_f")
                XCTAssertEqual(url.queryValue(for: "favcat"), "5")
                let header = try XCTUnwrap(restored.cookieHeader(for: url))
                XCTAssertTrue(header.contains("ipb_member_id=12"))
                XCTAssertTrue(header.contains("ipb_pass_hash=fixtureOnly"))
                XCTAssertEqual(header.contains("igneous=approved"), site == .private)
                XCTAssertNil(Session().cookieHeader(for: url))
            }
        }
    }

    func testSessionNeverSendsGalleryCredentialsToForeignDestinations() throws {
        let session = Session(member: "12", hash: "fixtureOnly", pass: "approved")
        for address in [
            "http://e-hentai.org/favorites.php", "https://e-hentai.org.evil.invalid/favorites.php",
            "https://evil.invalid@exhentai.org/favorites.php", "https://exhentai.org:8443/home.php",
            "https://images.hath.network/file.jpg", "https://ehgt.org/file.jpg",
        ] {
            XCTAssertNil(session.cookieHeader(for: try XCTUnwrap(URL(string: address))))
        }
    }

    @MainActor
    func testQuotaResetRequiresMatchingActiveQuote() {
        func quote(_ used: Int, _ cost: Int) -> ImageQuota {
            ImageQuota(mode: "account", used: used, limit: 2500, resetCost: cost, summary: "")
        }
        XCTAssertTrue(AccountSettings.mayReset(quote(7, 5), latest: quote(7, 5)))
        XCTAssertFalse(AccountSettings.mayReset(quote(7, 5), latest: quote(7, 6)))
        XCTAssertFalse(AccountSettings.mayReset(quote(7, 5), latest: quote(0, 5)))
        XCTAssertFalse(AccountSettings.mayReset(quote(0, 0), latest: quote(0, 0)))
    }

    func testUpdateRequiresExactMacReleaseAndTag() {
        let base = "https://github.com/uncat2310/CatViewer/releases/download"
        let asset = "CatViewer-macOS-Universal.dmg"
        let url = "\(base)/v3.0.1/\(asset)"
        XCTAssertTrue(MacUpdatePolicy.accepts(url: URL(string: url), version: "3.0.1"))
        XCTAssertFalse(MacUpdatePolicy.accepts(url: nil, version: "3.0.1"))
        for wrong in [
            "\(base)/v3.0.2/\(asset)", "\(base)/v3.0.1/sub/\(asset)", "\(base)/v3.0.1/CatViewer.ipa",
            url + "?redirect=1", url + ".zip", url.replacingOccurrences(of: "github.com", with: "github.com.example"),
            url.replacingOccurrences(of: "https:", with: "http:"),
        ] {
            XCTAssertFalse(MacUpdatePolicy.accepts(url: URL(string: wrong), version: "3.0.1"), wrong)
        }
    }

    func testUpdateRejectsMalformedVersions() {
        for version in ["", "3..1", "3.0.1-beta", "3.1", "../3.0.1", "3.0.1/abc", String(repeating: "9", count: 40)] {
            let url = MacUpdatePolicy.releases
                .appendingPathComponent("download/v\(version)/CatViewer-macOS-Universal.dmg")
            XCTAssertFalse(MacUpdatePolicy.accepts(url: url, version: version), version)
        }
    }

    func testCloudUpdateWarnsOnceAndAllowsSameBuildAfterMoving() throws {
        let suite = "CatViewer.Updates.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func offer(_ build: String, cloud: Bool = true, manual: Bool = false) -> MacUpdatePolicy.Presentation {
            MacUpdatePolicy.presentation(inCloud: cloud, build: build, manual: manual, defaults: defaults)
        }
        XCTAssertEqual(offer("20126"), .explainLocation)
        XCTAssertEqual(offer("20126"), .dismiss)
        XCTAssertEqual(offer("20126", manual: true), .explainLocation)
        XCTAssertEqual(offer("20126", cloud: false), .install)
        XCTAssertEqual(offer("20126", cloud: false, manual: true), .install)
        XCTAssertEqual(offer("20127"), .explainLocation)
    }

    func testUpdaterRequiresSignedFeedAndPackage() throws {
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        XCTAssertEqual(
            info["SUFeedURL"] as? String,
            "https://raw.githubusercontent.com/uncat2310/CatViewer/main/macos/appcast.xml")
        let publicKey = try XCTUnwrap(info["SUPublicEDKey"] as? String)
        XCTAssertEqual(Data(base64Encoded: publicKey)?.count, 32)
        for key in [
            "SURequireSignedFeed", "SURequireFeedBundleIdentifier", "SUVerifyUpdateBeforeExtraction",
            "SUEnableInstallerLauncherService",
        ] {
            XCTAssertEqual(info[key] as? Bool, true, key)
        }
        XCTAssertEqual(info["SUEnableAutomaticChecks"] as? Bool, false)
        XCTAssertEqual(info["SUAutomaticallyUpdate"] as? Bool, false)
    }

    private func isolatedSessionDirectory() throws -> URL {
        try XCTSkipUnless(SecureEnclave.isAvailable, "Requires a Mac with Secure Enclave")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory
    }

    private final class ReadCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func read() { lock.withLock { count += 1 } }
        var total: Int { lock.withLock { count } }
    }

    private func isolatedSyncDefaults() throws -> UserDefaults {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    func testWebDAVNewInstallReopenAndDisconnect() throws {
        let directory = try isolatedSessionDirectory()
        let defaults = try isolatedSyncDefaults()
        let item = directory.appendingPathComponent("webdav-v1.sealed")
        let profile = HistoryProfile(address: "https://example.org/dav/", user: "reader", token: "fixturePassword")
        func reopen() -> MacWebDAVStore {
            MacWebDAVStore(
                directory: directory, defaults: defaults,
                legacyRead: {
                    XCTFail("Unexpected Keychain read")
                    return nil
                },
                legacySave: { _ in XCTFail("Unexpected Keychain write") })
        }
        XCTAssertNil(try reopen().load(automatic: false))
        try reopen().save(profile)
        defaults.set(profile.device, forKey: "history-sync.device")
        let raw = try Data(contentsOf: item)
        for field in [profile.user, profile.token, profile.address, profile.device] {
            XCTAssertNil(raw.range(of: Data(field.utf8)))
        }
        for _ in 0..<5 {
            let value = try reopen().load(automatic: true)
            XCTAssertEqual(value?.device, profile.device)
            XCTAssertEqual(value?.token, profile.token)
        }
        try reopen().save(nil)
        XCTAssertFalse(FileManager.default.fileExists(atPath: item.path))
        XCTAssertNil(try reopen().load(automatic: true))
        XCTAssertNil(try reopen().load(automatic: false))
    }

    func testWebDAVMigrationIsSingleAndCannotReplaceSiteSession() throws {
        let directory = try isolatedSessionDirectory()
        let defaults = try isolatedSyncDefaults()
        let reads = ReadCounter()
        let profile = HistoryProfile(address: "https://example.org/dav/", user: "reader", token: "legacy")
        defaults.set(profile.device, forKey: "history-sync.device")
        let storage = MacWebDAVStore(
            directory: directory, defaults: defaults,
            legacyRead: {
                reads.read()
                return profile
            })
        let login = MacSessionStore(directory: directory)
        let account = Session(member: "42", hash: "fixture")
        try login.save(account)
        DispatchQueue.concurrentPerform(iterations: 12) { _ in
            XCTAssertEqual(try? storage.load(automatic: true)?.device, profile.device)
        }
        XCTAssertEqual(reads.total, 1)
        let item = directory.appendingPathComponent("webdav-v1.sealed")
        let site = directory.appendingPathComponent("session-v1.sealed")
        XCTAssertEqual(try login.restore(), account)
        for bad in [try Data(contentsOf: site), Data([0, 1])] {
            try bad.write(to: item, options: .atomic)
            XCTAssertThrowsError(try storage.load(automatic: true))
        }
        XCTAssertEqual(reads.total, 1)
        var updated = profile
        updated.token = "replacement"
        try storage.save(updated)
        XCTAssertEqual(try storage.load(automatic: true)?.token, updated.token)
        XCTAssertEqual(try login.restore(), account)
    }

    func testWebDAVCancelledPermissionWaitsForManualRetryAcrossLaunches() throws {
        let directory = try isolatedSessionDirectory()
        let defaults = try isolatedSyncDefaults()
        let reads = ReadCounter()
        let profile = HistoryProfile(address: "https://example.org/dav/", user: "reader", token: "legacy")
        defaults.set(profile.device, forKey: "history-sync.device")
        func reopen() -> MacWebDAVStore {
            MacWebDAVStore(
                directory: directory, defaults: defaults,
                legacyRead: {
                    reads.read()
                    if reads.total == 1 { throw CatError("Permission cancelled") }
                    return profile
                })
        }
        for _ in 0..<5 { XCTAssertThrowsError(try reopen().load(automatic: true)) }
        XCTAssertEqual(reads.total, 1)
        XCTAssertEqual(try reopen().load(automatic: false)?.device, profile.device)
        XCTAssertEqual(try reopen().load(automatic: true)?.token, profile.token)
        XCTAssertEqual(reads.total, 2)
    }

    func testWebDAVFallbackReusesAuthorizationUntilDisconnect() throws {
        let defaults = try isolatedSyncDefaults()
        let reads = ReadCounter()
        let profile = HistoryProfile(address: "https://example.org/dav/", user: "reader", token: "legacy")
        defaults.set(profile.device, forKey: "history-sync.device")
        let storage = MacWebDAVStore(
            defaults: defaults, hardware: false,
            legacyRead: {
                reads.read()
                return profile
            }, legacySave: { _ in })
        for _ in 0..<8 { XCTAssertEqual(try storage.load(automatic: true)?.token, profile.token) }
        var edited = profile
        edited.auto = false
        try storage.save(edited)
        XCTAssertEqual(try storage.load(automatic: false)?.auto, false)
        try storage.save(nil)
        defaults.removeObject(forKey: "history-sync.device")
        XCTAssertNil(try storage.load(automatic: true))
        XCTAssertEqual(reads.total, 1)
    }

    @MainActor
    func testRapidReturnAfterExchangeAdvancesPendingPageUpload() async throws {
        try await checkForegroundSync(duringExchange: false)
    }

    @MainActor
    func testActivationBurstDuringExchangeQueuesOneFollowUp() async throws {
        try await checkForegroundSync(duringExchange: true)
    }

    @MainActor
    private func checkForegroundSync(duringExchange: Bool) async throws {
        let defaults = try isolatedSyncDefaults()
        let library = LibraryStore(directory: try isolatedSessionDirectory())
        let storage = MacWebDAVStore(
            defaults: defaults, hardware: false, legacyRead: { nil }, legacySave: { _ in })
        let sync = HistorySync(defaults: defaults, credentials: storage)
        // Fail endpoint validation locally, after the library snapshot and before any network I/O.
        let profile = HistoryProfile(address: "invalid", user: "reader", token: "fixture")
        defaults.set(profile.device, forKey: "history-sync.device")
        try sync.setAuto(profile)
        var attempts = 0
        sync.member = { [weak sync] in
            attempts += 1
            if duringExchange && attempts == 1 {
                for _ in 0..<20 { sync?.activated(library) { _ in XCTFail("Unexpected change") } }
            }
            return ""
        }
        do {
            _ = try await sync.run(nil, library) { _ in XCTFail("Unexpected change") }
            XCTFail("Invalid endpoint should fail")
        } catch is CatError {}
        XCTAssertEqual(attempts, 1)
        if !duringExchange {
            sync.progress(library) { _ in XCTFail("Unexpected change") }
            for _ in 0..<20 { sync.activated(library) { _ in XCTFail("Unexpected change") } }
        }
        for _ in 0..<100 where attempts < 2 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(attempts, 2)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(attempts, 2)
        try sync.disconnect()
    }

    @MainActor
    func testReenablingAutoSyncAfterPendingTurnAllowsActivation() async throws {
        let defaults = try isolatedSyncDefaults()
        let library = LibraryStore(directory: try isolatedSessionDirectory())
        let storage = MacWebDAVStore(
            defaults: defaults, hardware: false, legacyRead: { nil }, legacySave: { _ in })
        let sync = HistorySync(defaults: defaults, credentials: storage)
        var profile = HistoryProfile()
        defaults.set(profile.device, forKey: "history-sync.device")
        try sync.setAuto(profile)
        sync.progress(library) { _ in XCTFail("Unexpected change") }
        profile.auto = false
        try sync.setAuto(profile)
        profile.auto = true
        try sync.setAuto(profile)
        // Empty endpoint makes the activation clear the marker without contacting a server.
        sync.activated(library) { _ in XCTFail("Unexpected change") }
        for _ in 0..<100 where defaults.bool(forKey: "history-sync.auto") {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(defaults.bool(forKey: "history-sync.auto"))
        try sync.disconnect()
    }

    @MainActor
    func testAutoSyncCoalescesActivationDuringCredentialRead() async throws {
        let directory = try isolatedSessionDirectory()
        let defaults = try isolatedSyncDefaults()
        defaults.set(true, forKey: "history-sync.auto")
        defaults.set("fixture", forKey: "history-sync.device")
        let library = LibraryStore(directory: directory)
        let reads = ReadCounter()
        let storage = MacWebDAVStore(
            directory: directory, defaults: defaults,
            legacyRead: {
                reads.read()
                Thread.sleep(forTimeInterval: 0.15)
                throw CatError("Cancelled")
            })
        let sync = HistorySync(defaults: defaults, credentials: storage)
        sync.schedule(library, delay: 0) { _ in XCTFail("Unexpected change") }
        for _ in 0..<100 where reads.total == 0 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(sync.busy)
        for _ in 0..<20 { sync.activated(library) { _ in XCTFail("Unexpected change") } }
        do {
            _ = try await sync.loadProfile(automatic: false)
            XCTFail("The in-flight failure should be shared")
        } catch {}
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertFalse(sync.busy)
        sync.message = "idle"
        sync.activated(library) { _ in XCTFail("Unexpected change") }
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertEqual(sync.message, "idle")
        XCTAssertEqual(reads.total, 1)
        try sync.disconnect()
        XCTAssertFalse(defaults.bool(forKey: "history-sync.auto"))
    }

    func testSealedSessionSurvivesReopenAccountChangeAndRepeatedSignOut() throws {
        let directory = try isolatedSessionDirectory()
        let file = directory.appendingPathComponent("session-v1.sealed")
        let store = MacSessionStore(directory: directory)
        XCTAssertEqual(try store.restore(), Session())
        let first = Session(
            member: "123456789012", hash: "fixtureHashOnly", pass: "fixturePrivatePass", accessKey: "fixtureAccessKey")
        try store.save(first)
        let sealed = try Data(contentsOf: file)
        XCTAssertFalse(sealed.isEmpty)
        for field in [first.member, first.hash, first.pass, first.accessKey] {
            XCTAssertNil(sealed.range(of: Data(field.utf8)))
        }

        let reopened = MacSessionStore(directory: directory)
        XCTAssertEqual(try reopened.restore(), first)
        let second = Session(member: "42", hash: "secondFixtureHash")
        try reopened.save(second)
        let switched = MacSessionStore(directory: directory)
        XCTAssertEqual(try switched.restore(), second)
        try switched.save(Session())
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        let signedOut = MacSessionStore(directory: directory)
        XCTAssertEqual(try signedOut.restore(), Session())
        try signedOut.save(Session())
        XCTAssertEqual(try MacSessionStore(directory: directory).restore(), Session())
    }

    func testSealedSessionRejectsTamperingAndTruncatedFiles() throws {
        let directory = try isolatedSessionDirectory()
        let file = directory.appendingPathComponent("session-v1.sealed")
        let account = Session(member: "42", hash: "fixtureHashOnly")
        try MacSessionStore(directory: directory).save(account)
        let sealed = try Data(contentsOf: file)
        var envelope = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: sealed, options: [], format: nil) as? [String: Data])
        var ciphertext = try XCTUnwrap(envelope["ciphertext"])
        ciphertext[try XCTUnwrap(ciphertext.indices.last)] ^= 1
        envelope["ciphertext"] = ciphertext
        let tampered = try PropertyListSerialization.data(fromPropertyList: envelope, format: .binary, options: 0)
        for invalid in [tampered, Data(sealed.prefix(sealed.count / 2)), Data()] {
            try invalid.write(to: file, options: .atomic)
            XCTAssertThrowsError(try MacSessionStore(directory: directory).restore())
        }
    }

    func testAccessErrorsSeparateConnectionProblemsFromExpiredSessions() throws {
        for code in [URLError.Code.timedOut, .networkConnectionLost, .dnsLookupFailed, .notConnectedToInternet] {
            XCTAssertEqual(URLError(code).accessIssue, .network)
        }
        XCTAssertEqual(URLError(.cancelled).accessIssue, .other)
        XCTAssertEqual(NSError(domain: "test", code: NSURLErrorTimedOut).accessIssue, .other)
        XCTAssertThrowsError(try NetworkClient.parseProxy("bad-proxy")) { error in
            XCTAssertEqual(error.accessIssue, .network)
        }
        for site in Site.allCases {
            let url = CatalogRequest(site: site, channel: .cloud).url()
            let access: AccessIssue = site == .private ? .privateDenied : .loginRequired
            for (html, expected) in [
                ("<p>This page requires you to log on.</p>", access),
                ("<input type='password'>", access),
                ("<div id='challenge-form'></div>", AccessIssue.challenge),
                ("<p>Logged in as demo</p>", .other),
                ("<p>Temporarily banned</p>", .other),
                ("<p>Log In</p>", .other),
            ] {
                XCTAssertThrowsError(try HTMLParser.catalog(base: url, html: html)) { error in
                    XCTAssertEqual(error.accessIssue, expected, html)
                }
            }
        }
        XCTAssertThrowsError(try HTMLParser.parseImageQuota(html: "<title>Just a moment…</title>")) { error in
            XCTAssertEqual(error.accessIssue, .challenge)
        }
    }

    func testStandaloneLoginRestoresAndReplacesOnlyTheCurrentAccount() async throws {
        let service = "catviewer.unit.\(UUID().uuidString)"
        let keychain = KeychainSessionStore(service: service)
        defer { keychain.save(Session()) }
        var value = try Session.fromCookies("ipb_member_id=99; ipb_pass_hash=fixtureOnly")
        XCTAssertTrue(keychain.save(value))
        XCTAssertEqual(KeychainSessionStore(service: service).load(), value)
        value.pass = "fixtureOnly"
        XCTAssertTrue(keychain.save(value))
        let restored = KeychainSessionStore(service: service).load()
        XCTAssertEqual(restored, value)
        XCTAssertTrue(restored.privateReady)
        let replacement = Session(member: "42", hash: "otherHash")
        XCTAssertTrue(keychain.save(replacement))
        XCTAssertEqual(KeychainSessionStore(service: service).load(), replacement)
        XCTAssertNotEqual(restored.cacheKey, replacement.cacheKey)
        XCTAssertTrue(keychain.save(Session()))
        XCTAssertTrue(keychain.save(Session()), "Signing out twice is safe")
        XCTAssertEqual(KeychainSessionStore(service: service).load(), Session())
    }

    func testArchiveOverflowFailsBeforeTouchingDestination() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let entry = ZipWriter.EntryInput(filename: String(repeating: "风", count: 30000), fileURL: dir)
        XCTAssertThrowsError(try ZipWriter.write(entries: [entry], to: dir))
        XCTAssertThrowsError(try ZipWriter.write(entries: Array(repeating: entry, count: 65536), to: dir))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
    }
}

#if DEBUG
    /// Every URL in these tests is handled here, including unsupported destinations.
    /// No shared cookie jar, registered global protocol, browser, or real connection.
    private final class AccountFixture: URLProtocol, @unchecked Sendable {
        static func transport() -> URLSession {
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [AccountFixture.self]
            config.httpCookieStorage = nil
            config.httpShouldSetCookies = false
            config.urlCache = nil
            return URLSession(configuration: config)
        }

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}

        override func startLoading() {
            guard let url = request.url else { return reject() }
            let header = request.value(forHTTPHeaderField: "Cookie") ?? ""
            let authenticated = header.contains("ipb_member_id=12") && header.contains("ipb_pass_hash=fixtureOnly")
            let granted = header.contains("igneous=approved")
            var status = 200
            var fields: [String: String] = [:]
            var body = ""
            switch (url.host, url.path) {
            case ("e-hentai.org", "/network-test") where header.isEmpty:
                if request.timeoutInterval > 10 {
                    client?.urlProtocol(self, didFailWithError: URLError(.dnsLookupFailed))
                    return
                }
                body = "recovered"
            case ("e-hentai.org", "/home.php") where authenticated:
                fields["Set-Cookie"] = "sk=profileKey; Domain=.e-hentai.org; Path=/; Secure"
            case ("e-hentai.org", "/s/key/1-1"):
                body = header.contains("sk=profileKey") ? "profiled" : "default"
            case ("api.e-hentai.org", "/api.php") where header.contains("sk=profileKey"):
                body = #"{"i3":"<img id='img' src='https://ehgt.org/profiled.jpg'>"}"#
            case ("e-hentai.org", "/watched"):
                body = header.contains("sk=profileKey") ? "watched" : "empty"
            case ("e-hentai.org", "/expired"):
                status = 302
                fields["Location"] = "https://forums.e-hentai.org/index.php?act=Login&CODE=00"
            case ("e-hentai.org", "/redirect"):
                status = 302
                fields["Location"] = "https://forums.e-hentai.org.example.com/index.php?act=Login"
            case ("e-hentai.org", "/challenge"):
                status = 403
                fields["cf-mitigated"] = "challenge"
            case ("e-hentai.org", "/blocked"):
                status = 403
            case ("e-hentai.org", "/proxy"):
                status = 407
            case ("e-hentai.org", "/quota"):
                status = 509
            case ("exhentai.org", "/denied"):
                status = 401
            case ("e-hentai.org", "/favorites.php"):
                if header.contains("ipb_member_id=13") {
                    body = "<title>Just a moment…</title><p>Verify you are human</p>"
                } else if authenticated && !header.contains("igneous=") {
                    body = "<p>You do not have any favorites</p>"
                } else {
                    status = 403
                }
            case ("exhentai.org", "/") where authenticated && !header.contains("igneous="):
                status = 302
                fields = [
                    "Set-Cookie": "igneous=approved; Path=/; Secure; HttpOnly",
                    "Location": "https://exhentai.org/after-login",
                ]
            case ("exhentai.org", "/favorites.php") where authenticated:
                if header.contains("igneous=wrongSite") {
                    status = 302
                    fields["Location"] = "https://e-hentai.org/favorites.php"
                } else if header.contains("igneous=stale") {
                    status = 403
                    fields["Set-Cookie"] = "igneous=expired; Path=/; Secure; HttpOnly"
                } else if granted {
                    body = """
                        <a href="?favcat=2">Saved</a>
                        <div class="itg"><div class="gl1t"><a href="/g/123/abcdef1212/">Sample</a></div></div>
                        """
                } else {
                    status = 403
                }
            case ("exhentai.org", "/fullimg/123/2/sampleToken/file.gif") where authenticated && granted:
                status = 302
                fields["Location"] = "https://images.hath.network/file.gif"
            case ("images.hath.network", "/file.gif") where header.isEmpty:
                body = "GIF89a"
            case ("s.exhentai.org", "/cover") where authenticated && granted:
                status = 302
                fields["Location"] = "https://ehgt.org/cover"
            case ("ehgt.org", "/cover") where header.isEmpty:
                body = "public cover"
            default: return reject()
            }
            guard
                let response = HTTPURLResponse(
                    url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: fields)
            else { return reject() }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if !body.isEmpty { client?.urlProtocol(self, didLoad: Data(body.utf8)) }
            client?.urlProtocolDidFinishLoading(self)
        }

        private func reject() {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
        }
    }

    extension AccountTests {
        func testGuestNetworkRecoveryNeverReplaysForms() async throws {
            let url = try XCTUnwrap(URL(string: "https://e-hentai.org/network-test"))
            let client = NetworkClient(testSession: AccountFixture.transport())
            let result = try await client.fetchHTML(url, session: Session())
            XCTAssertEqual(result, "recovered")
            do {
                _ = try await client.fetchHTML(url, form: [("test", "local")], session: Session())
                XCTFail("A form must not enter the GET recovery path")
            } catch {
                XCTAssertEqual((error as? URLError)?.code, .dnsLookupFailed)
            }
        }

        func testReadingUsesAccountSettingsOnFirstPageAndShowPage() async throws {
            let transport = AccountFixture.transport()
            defer { transport.invalidateAndCancel() }
            let account = Session(member: "12", hash: "fixtureOnly")
            let page = try XCTUnwrap(URL(string: "https://e-hentai.org/s/key/1-1"))
            let client = NetworkClient(testSession: transport)
            let html = try await client.fetchHTML(page, session: account)
            XCTAssertEqual(html, "profiled")
            let gallery = Gallery(url: "https://e-hentai.org/g/1/0123456789/", title: "Test")
            let next = try await client.fetchShowPage(
                pageURL: page, gallery: gallery, number: 2, showKey: "test", auth: account)
            XCTAssertEqual(next.image.lastPathComponent, "profiled.jpg")
        }

        func testMissingSettingsKeyLoadsBeforeWatchedAndStaysAccountScoped() async throws {
            let transport = AccountFixture.transport()
            defer { transport.invalidateAndCancel() }
            let client = NetworkClient(testSession: transport)
            let account = Session(member: "12", hash: "fixtureOnly")
            let url = try XCTUnwrap(URL(string: "https://e-hentai.org/watched"))
            let enabled = try await client.fetchHTML(url, session: account)
            XCTAssertEqual(enabled, "watched")
            let guest = try await client.fetchHTML(url, session: Session())
            XCTAssertEqual(guest, "empty")
            var other = account
            other.accessKey = "anotherKey"
            XCTAssertNotEqual(other.cacheKey, account.cacheKey)
            let direct = try await client.fetchHTML(url, session: other)
            XCTAssertEqual(direct, "empty")
        }

        func testClassifiesHTTPFailureOnlyWithRelevantEvidence() async throws {
            let transport = AccountFixture.transport()
            defer { transport.invalidateAndCancel() }
            let client = NetworkClient(testSession: transport)
            let account = Session(member: "12", hash: "fixtureOnly", pass: "stale")
            let cases: [(String, AccessIssue)] = [
                ("e-hentai.org/expired", .loginRequired),
                ("e-hentai.org/redirect", .other),
                ("e-hentai.org/challenge", .challenge),
                ("e-hentai.org/blocked", .other),
                ("e-hentai.org/proxy", .network),
                ("e-hentai.org/quota", .quota),
                ("exhentai.org/denied", .privateDenied),
                ("exhentai.org/favorites.php", .privateDenied),
            ]
            for (target, expected) in cases {
                let url = try XCTUnwrap(URL(string: "https://" + target))
                do {
                    _ = try await client.fetchHTML(url, session: account)
                    XCTFail("Unexpected success at " + target)
                } catch {
                    XCTAssertEqual(error.accessIssue, expected, target)
                }
            }
        }

        func testDirectLoginRenewsOnRedirectAndRestoresCloudFavoritesOnFreshTransport() async throws {
            let first = AccountFixture.transport()
            defer { first.invalidateAndCancel() }
            let account = Session(member: "12", hash: "fixtureOnly", pass: "stale")
            let result = try await VerifiedLogin.check(account, using: NetworkClient(testSession: first))
            XCTAssertNil(result.privateFailure)
            XCTAssertEqual(result.session.pass, "approved")
            let saved = try JSONEncoder().encode(result.session)

            let second = AccountFixture.transport()
            defer { second.invalidateAndCancel() }
            let client = NetworkClient(testSession: second)
            let restored = try JSONDecoder().decode(Session.self, from: saved)
            for site in Site.allCases {
                try await client.probe(site: site, auth: restored)
                let url = CatalogRequest(site: site, channel: .cloud).url()
                let html = try await client.fetchHTML(url, session: restored)
                let catalog = try HTMLParser.catalog(base: url, html: html)
                XCTAssertEqual(catalog.galleries.map(\.title), site == .private ? ["Sample"] : [])
                XCTAssertEqual(catalog.folders.map(\.slot), site == .private ? [2] : [])
            }
        }

        func testChallengeAndWrongSiteRedirectCannotProveAccountAccess() async throws {
            let transport = AccountFixture.transport()
            defer { transport.invalidateAndCancel() }
            let client = NetworkClient(testSession: transport)
            for (site, account, expected) in [
                (Site.public, Session(member: "13", hash: "fixtureOnly"), AccessIssue.challenge),
                (Site.private, Session(member: "12", hash: "fixtureOnly", pass: "wrongSite"), .other),
            ] {
                do {
                    try await client.probe(site: site, auth: account)
                    XCTFail("Unexpected access to \(site.host)")
                } catch {
                    XCTAssertTrue(error is CatError)
                    XCTAssertEqual(error.accessIssue, expected)
                }
            }
        }

        func testPrivateOriginalCanRedirectToImageServerWithoutForwardingCredentials() async throws {
            let transport = AccountFixture.transport()
            defer { transport.invalidateAndCancel() }
            let account = Session(member: "12", hash: "fixtureOnly", pass: "approved")
            let url = try XCTUnwrap(URL(string: "https://exhentai.org/fullimg/123/2/sampleToken/file.gif"))
            let bytes = try await NetworkClient(testSession: transport).fetchImageData(url, auth: account)
            XCTAssertEqual(imageExtension(from: bytes), "gif")
        }

        func testPrivateCoverRedirectDoesNotForwardCredentialsToPublicCDN() async throws {
            let transport = AccountFixture.transport()
            defer { transport.invalidateAndCancel() }
            let account = Session(member: "12", hash: "fixtureOnly", pass: "approved")
            let url = try XCTUnwrap(URL(string: "https://s.exhentai.org/cover"))
            let bytes = try await NetworkClient(testSession: transport).fetchCoverData(url, auth: account)
            XCTAssertEqual(bytes, Data("public cover".utf8))
        }
    }
#endif

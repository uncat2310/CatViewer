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
            rootView: GeneralSettings().environment(model).defaultAppStorage(defaults).frame(width: 480))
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

    func testUpdatesRequireMacBinaryOnProjectRelease() throws {
        func release(_ tag: String, _ name: String, owner: String = "uncat2310") -> String {
            let root = "https://github.com/\(owner)/CatViewer/releases"
            return """
                {"tag_name":"\(tag)","html_url":"\(root)/tag/\(tag)","draft":false,"prerelease":false,
                "assets":[{"name":"\(name)","browser_download_url":"\(root)/download/\(tag)/\(name)"}]}
                """
        }
        let invalid = [
            release("v7", "CatViewer.ipa"), release("v6", "CatViewer-macOS-Source.zip"),
            release("v5", "CatViewer-macOS.zip", owner: "another"), release("v4-beta", "CatViewer-macOS.zip"),
        ]
        func releases(_ items: [String]) -> Data { Data(("[" + items.joined(separator: ",") + "]").utf8) }
        XCTAssertNil(try MacRelease.newest(in: releases(invalid)))
        let mixed = invalid + [release("v2", "CatViewer-macOS.dmg"), release("v3", "CatViewer-macOS-Universal.zip")]
        XCTAssertEqual(try MacRelease.newest(in: releases(mixed))?.tagName, "v3")
    }

    private func updateData(tag: String = "v99.1.2", page: String? = nil, assets: [(String, String)]) throws -> Data {
        let root = "https://github.com/uncat2310/CatViewer/releases"
        let record: [String: Any] = [
            "tag_name": tag, "html_url": page ?? "\(root)/tag/\(tag)", "draft": false, "prerelease": false,
            "assets": assets.map { ["name": $0.0, "browser_download_url": $0.1] },
        ]
        return try JSONSerialization.data(withJSONObject: [record])
    }

    func testUpdateDownloadRejectsMismatchedOrNestedAssetPaths() throws {
        let root = "https://github.com/uncat2310/CatViewer/releases"
        let name = "CatViewer-macOS-Universal.dmg"
        let valid = "\(root)/download/v99.1.2/\(name)"
        let bad = [
            "\(root)/download/v1/\(name)", "\(root)/download/v99.1.2/sub/\(name)",
            "\(root)/download/v99.1.2/%2e%2e%2f\(name)", "\(root)/download/v99.1.2/other.zip",
            "\(valid)?redirect=example.com", "\(valid)#fragment",
            valid.replacingOccurrences(of: "github.com", with: "github.com.example.com"),
            valid.replacingOccurrences(of: "https://", with: "http://"),
            valid.replacingOccurrences(of: "https://", with: "https://foo@"),
        ]
        for url in bad {
            XCTAssertNil(try MacRelease.newest(in: updateData(assets: [(name, url)])), url)
        }
        for other in [
            "CatViewer-macOS-Android.zip", "CatViewer-macOS-Universal.dSYM.zip", "CatViewer-macOS.zip.dmg",
            "CatViewer-macOS-1.2.3.dmg",
        ] {
            XCTAssertNil(try MacRelease.newest(in: updateData(assets: [(other, "\(root)/download/v99.1.2/\(other)")])))
        }
        XCTAssertNil(try MacRelease.newest(in: updateData(page: "\(root)/tag/v99.1.0", assets: [(name, valid)])))
        let nested = "v99.1.2+test/x"
        XCTAssertNil(
            try MacRelease.newest(in: updateData(tag: nested, assets: [(name, "\(root)/download/\(nested)/\(name)")])))
    }

    @MainActor
    func testUpdatePrefersDMGCoalescesChecksAndOpensOnlyOnDemand() async throws {
        let location = "https://github.com/uncat2310/CatViewer/releases/download/v99.1.2/"
        let dmg = "CatViewer-macOS-Universal.dmg"
        let zip = "CatViewer-macOS-Universal.zip"
        let data = try updateData(assets: [(zip, location + zip), (dmg, location + dmg)])
        let update = UpdateCheck()
        await update.check(manual: false) {
            await update.check(manual: true) {
                XCTFail("Second request started during active check")
                return Data()
            }
            return data
        }
        await update.check(manual: true) {
            XCTFail("Just completed a successful check")
            return Data()
        }
        XCTAssertEqual(update.available?.downloadURL.absoluteString, location + dmg)
        XCTAssertNil(update.downloadHelp)
        var opened = [URL]()
        XCTAssertFalse(
            update.download {
                opened.append($0)
                return false
            })
        XCTAssertTrue(update.downloadHelp?.contains("发布说明") == true)
        XCTAssertTrue(
            update.download {
                opened.append($0)
                return true
            })
        XCTAssertEqual(opened.map(\.absoluteString), [location + dmg, location + dmg])
        XCTAssertTrue(update.downloadHelp?.contains("磁盘映像") == true)
    }

    @MainActor
    func testUpdateNetworkFailureAllowsImmediateRetryAndZIPFallback() async throws {
        let zip = "CatViewer-macOS-Universal.zip"
        let path = "https://github.com/uncat2310/CatViewer/releases/download/v99.1.2/" + zip
        let update = UpdateCheck()
        await update.check(manual: true) { throw URLError(.timedOut) }
        XCTAssertNil(update.available)
        XCTAssertFalse(
            update.download { _ in
                XCTFail("No trusted URL")
                return true
            })
        let data = try updateData(assets: [(zip, path)])
        await update.check(manual: true) { data }
        XCTAssertEqual(update.available?.downloadURL.absoluteString, path)
    }

    private func isolatedSessionDirectory() throws -> URL {
        try XCTSkipUnless(SecureEnclave.isAvailable, "Requires a Mac with Secure Enclave")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory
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

    func testStandaloneLoginRestoresAndReplacesOnlyTheCurrentAccount() throws {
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

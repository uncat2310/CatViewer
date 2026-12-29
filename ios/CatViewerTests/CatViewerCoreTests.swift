import CryptoKit
import XCTest

@testable import CatViewer

final class CatViewerCoreTests: XCTestCase {
    func testNetworkRecoveryPolicy() throws {
        let site = try XCTUnwrap(URL(string: "https://e-hentai.org/"))
        let other = try XCTUnwrap(URL(string: "https://example.org/"))
        for code: URLError.Code in [
            .timedOut, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed,
        ] {
            XCTAssertTrue(NetworkClient.canRetryRead(code, url: site, isRead: true))
            XCTAssertFalse(NetworkClient.canRetryRead(code, url: site, isRead: false))
            XCTAssertFalse(NetworkClient.canRetryRead(code, url: other, isRead: true))
        }
        for code: URLError.Code in [.cancelled, .notConnectedToInternet, .serverCertificateUntrusted, .badURL] {
            XCTAssertFalse(NetworkClient.canRetryRead(code, url: site, isRead: true))
        }
        XCTAssertTrue(URLError(.cannotFindHost).userMessage.contains("DNS"))
        XCTAssertTrue(URLError(.timedOut).userMessage.contains("超时"))
    }

    func testHistoryProfileStorage() throws {
        let account = "test-" + UUID().uuidString
        defer { try? HistoryProfile.save(nil, account: account) }
        var sample = HistoryProfile(address: "https://example.org/", token: "test")
        XCTAssertNil(try HistoryProfile.read(account: account))
        try HistoryProfile.save(sample, account: account)
        XCTAssertEqual(try HistoryProfile.read(account: account)?.device, sample.device)
        sample.auto = false
        try HistoryProfile.save(sample, account: account)
        XCTAssertEqual(try HistoryProfile.read(account: account)?.auto, false)
        try HistoryProfile.save(nil, account: account)
        XCTAssertNil(try HistoryProfile.read(account: account))
    }

    func testFavoritePopupReadsSiblingNamesAndKeepsSlots() throws {
        let html = """
            <div class="nosel">
              <div><div><input name="favcat" value="0"></div><div></div><div>Favorites 0</div><div class="c"></div></div>
              <div><div><input name="favcat" value="2" checked></div><div></div><div>NTR</div><div class="c"></div></div>
              <div><div><input name="favcat" value="4"></div><div></div><div>A &amp; B</div><div class="c"></div></div>
              <input name="favcat" value="favdel">
            </div><textarea name="favnote">note</textarea>
            """
        let options = try HTMLParser.favoriteOptions(html: html)
        let sorted = options.folders.sorted(by: FavoriteFolder.namedFirst)
        XCTAssertEqual(sorted.map(\.displayName), ["NTR", "A & B", "收藏夹 1"])
        XCTAssertEqual(sorted.map(\.slot), [2, 4, 0])
        XCTAssertEqual(options.selected, 2)
        XCTAssertEqual(options.note, "note")
    }

    func testFolderOrderSurvivesRenamesAndIsScopedToAccount() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let order = CloudFolderOrder(member: "a", defaults: defaults)
        var rows = (0..<10).map { FavoriteFolder(slot: $0, label: $0 == 2 ? "A" : "") }
        order.pinInitialOrder(Array(rows.prefix(2)))
        XCTAssertNil(order.saved)
        order.pinInitialOrder(rows)
        rows[9] = FavoriteFolder(slot: 9, label: "B")
        order.pinInitialOrder(rows)
        XCTAssertEqual(order.ordered(rows).map(\.slot), [2, 0, 1, 3, 4, 5, 6, 7, 8, 9])
        order.save(Array((0..<10).reversed()))
        order.save(Array(repeating: 1, count: 10))
        XCTAssertEqual(
            CloudFolderOrder(member: "a", defaults: defaults).ordered([rows[2], rows[9]]).map(\.slot), [9, 2])
        XCTAssertNil(CloudFolderOrder(member: "b", defaults: defaults).saved)
    }

    func testFolderSyncCompatibilityAndPriority() throws {
        let key = SymmetricKey(data: Data(0..<32))
        let account = SyncedFolderOrder.account("42")
        let fixture =
            "CV3.AAECAwQFBgcICQoLdDvnKvPcoHjoIqfv09AZD7vutQCTTjpEWVPWtyxeZdBlKZnLmPgir0X"
            + "FTI7tskte3GpQv2qwwr9b9B18edKTjMoN8Urj4RZRLGSaXt+/NNEIvfhQRVdmXsUI77UpMahyaZx41ajUXU82"
        let data = try HistoryTransport.open(fixture, key: key)
        let value = try SyncedFolderOrder.parse(data, account: account)
        XCTAssertEqual(value.slots, [9, 0, 7, 1, 2, 3, 4, 5, 6, 8])
        XCTAssertEqual(value.at, 1_700_000_000_000)
        XCTAssertEqual(value.data(account), data)
        XCTAssertThrowsError(try SyncedFolderOrder.parse(data, account: SyncedFolderOrder.account("43")))
        XCTAssertThrowsError(try SyncedFolderOrder.parse(Data((account + ":1:0000000000").utf8), account: account))
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = CloudFolderOrder(member: "42", defaults: defaults)
        let rows = (0..<10).map { FavoriteFolder(slot: $0, label: "") }
        XCTAssertFalse(prefs.pinInitialOrder(rows))
        XCTAssertNil(prefs.synced)
        prefs.receive(value)
        XCTAssertEqual(prefs.synced, value)
        prefs.save(Array(0..<10))
        XCTAssertTrue(try XCTUnwrap(prefs.synced).newer(than: value))
    }

    func testNamedFoldersBeforeNumberedFolders() {
        let slots = [
            FavoriteFolder(slot: 9, label: "Favorites 9"), FavoriteFolder(slot: 2, label: "Travel"),
            FavoriteFolder(slot: 0, label: ""), FavoriteFolder(slot: 5, label: "Art"),
        ]
        XCTAssertEqual(slots.sorted(by: FavoriteFolder.namedFirst).map(\.slot), [2, 5, 0, 9])
    }

    func testWebDAVOnlyUpgrade() throws {
        let old = HistoryProfile(address: "https://example.org/dav/", user: "reader", token: "dummy")
        let data = try JSONEncoder().encode(old)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(json["gist"])
        XCTAssertNil(json["key"])
        json["key"] = "old"
        json["gist"] = false
        let dav = try HistoryProfile.restore(JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(dav.device, old.device)
        XCTAssertEqual(dav.token, old.token)
        json["gist"] = true
        let draft = try HistoryProfile.restore(JSONSerialization.data(withJSONObject: json))
        XCTAssertTrue(draft.token.isEmpty && draft.user.isEmpty && draft.address.isEmpty)
        XCTAssertThrowsError(try HistoryTransport.endpoint(draft))
    }

    func testPasswordRotationKeepsDirectory() throws {
        var p = HistoryProfile(address: "https://example.org/dav", user: "reader", token: "one")
        let directory = try HistoryTransport.endpoint(p)
        p.address = "https://example.org/dav/CatViewer/"
        p.token = "two"
        XCTAssertEqual(try HistoryTransport.endpoint(p), directory)
        let file = Data(repeating: 1, count: 32).base64EncodedData()
        let text = try HistoryTransport.encode([:], key: HistoryTransport.directoryKey(file))
        XCTAssertEqual(try HistoryTransport.decode(text, key: HistoryTransport.directoryKey(file)), [])
        XCTAssertThrowsError(try HistoryTransport.directoryKey(Data()))
        XCTAssertThrowsError(try HistoryTransport.decode(text, key: SymmetricKey(size: .bits256)))
    }

    @MainActor
    func testProgressDelay() {
        XCTAssertEqual(HistorySync.progressDelay(now: 100, first: 100, last: nil), 2000)
        XCTAssertEqual(HistorySync.progressDelay(now: 102, first: 102, last: 100), 10000)
        XCTAssertEqual(HistorySync.progressDelay(now: 119, first: 100, last: 99), 1000)
        XCTAssertEqual(HistorySync.progressDelay(now: 121, first: 100, last: nil), 0)
    }

    func testSyncedRemovalAndReadingAgain() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = LibraryStore(directory: dir)
        _ = await store.loadAsync()
        let g = Gallery(url: "https://e-hentai.org/g/123/0123456789/", title: "A")
        _ = store.toggleFavorite(gallery: g)
        let read = try XCTUnwrap(store.recordProgress(gallery: g, page: 8))
        let initial = HistoryRecord(read)
        let deletion = HistoryRecord(deleting: g.url, at: initial.at)
        XCTAssertTrue(deletion.valid && deletion.newer(than: initial))
        let kept = try XCTUnwrap(store.applyHistory([g.url: deletion], before: [g.key: read]))
        XCTAssertTrue(kept[g.key]?.favorite == true && kept[g.key]?.page == 0)
        var again = read
        again.page = 3
        again.timestamp += 1
        let next = HistoryRecord(again)
        XCTAssertTrue(next.newer(than: deletion))
        let restored = try XCTUnwrap(store.applyHistory([g.url: next], before: kept))
        XCTAssertEqual(restored[g.key]?.page, 3)
        let clear = HistoryRecord(deleting: "*", at: next.at)
        let compact = HistoryTransport.compact(["*": clear, g.url: next])
        XCTAssertEqual(compact.count, 1)
        XCTAssertEqual(store.applyHistory(compact, before: restored)?[g.key]?.page, 0)
    }

    func testHistoryMetadataBackfillsWithoutMovingProgress() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = LibraryStore(directory: dir)
        _ = await store.loadAsync()
        let url = "https://e-hentai.org/g/123/0123456789/"
        let stub = Gallery(url: url, title: "Test", pages: 100)
        _ = store.toggleFavorite(gallery: stub)
        let read = try XCTUnwrap(store.recordProgress(gallery: stub, page: 7))
        var g = Gallery(
            url: url, title: "Test", cover: "https://ehgt.org/x.jpg", category: "Manga",
            pages: 100, language: "Chinese", rating: "4.7", posted: "2026-01-01")
        g.catalogTags = [try XCTUnwrap(CatalogTag("language:chinese", color: 12))]
        let rich = HistoryRecord(LibraryEntry(gallery: g, page: 6, timestamp: read.timestamp - 1))
        let merged = HistoryRecord(read).merging(rich)
        let key = SymmetricKey(size: .bits256)
        let data = try HistoryTransport.encode([url: merged], key: key)
        let remote = try XCTUnwrap(HistoryTransport.decode(data, key: key).first)
        let result = try XCTUnwrap(store.applyHistory([url: remote], before: [g.key: read])?[g.key])
        XCTAssertEqual(result.gallery.cover, g.cover)
        XCTAssertEqual(result.gallery.rating, "4.7")
        XCTAssertEqual(result.gallery.catalogTags?.first?.key, "language:chinese")
        XCTAssertNil(result.gallery.catalogTags?.first?.color)
        XCTAssertEqual(result.page, 7)
        XCTAssertTrue(result.favorite && read.timestamp == result.timestamp)
        XCTAssertNil(HistoryRecord(deleting: url, at: merged.at).merging(merged).meta)
        XCTAssertEqual(HistoryMetadata.safeCover("https://ehgt.org.example.net/x"), "")
    }

    func testHistoryInteroperability() throws {
        let key = SymmetricKey(data: Data((0..<32).map(UInt8.init)))
        let text =
            "CV3.AAECAwQFBgcICQoLHHn0breJ4CGvKeP/wZpCQqyzqlyVFSsdUUmK93pGZ50wIp3Tn/Agq0CRSdqwvgca"
            + "wnsU5C66xvgFtWxwYJeAnJUe6lijsEEEb3aQWtujLJhZ7axATFJkRN+c6u5CwY69+8hp1pRx+CqsLEPvA/4e"
            + "4x6ytkYBNDS/M5lo5A=="
        let result = try HistoryTransport.decode(text, key: key)
        let record = try XCTUnwrap(result.first)
        XCTAssertEqual(record.page, 17)
        XCTAssertEqual(record.at, 1_700_000_000_020)
        XCTAssertThrowsError(try HistoryTransport.decode(text, key: SymmetricKey(size: .bits256)))
        let encoded = try HistoryTransport.encode([record.url: record], key: key)
        XCTAssertNotEqual(text, encoded)
        XCTAssertEqual(try HistoryTransport.decode(encoded, key: key), result)
        let p = HistoryProfile(address: "https://example.org/dav/CatViewer/", user: "tester")
        XCTAssertEqual(try HistoryTransport.endpoint(p).path, "/dav/CatViewer")
    }

    func testCloudCommentVerifiesReadbackWithoutRetrying() async throws {
        let before = "<textarea name='commenttext_new'></textarea><div class='c6'>first</div>"
        var requests = [String]()
        try await GalleryRepository.submitComment(text: "more\ntext") { form in
            requests.append(form == nil ? "GET" : "POST")
            if let form {
                XCTAssertEqual(form.count, 1)
                XCTAssertEqual(form.first?.0, "commenttext_new")
                XCTAssertEqual(form.first?.1, "more\ntext")
                return ""
            }
            return requests.count == 1 ? before : "<div class='c6'>first<br>more text</div>"
        }
        XCTAssertEqual(requests, ["GET", "POST", "GET"])
        for page in [before, "<div class='c6'>first</div>"] {
            var writes = 0
            do {
                try await GalleryRepository.submitComment(text: "first") { form in
                    if form != nil { writes += 1 }
                    return page
                }
                XCTFail("Existing text must not confirm publication")
            } catch {
                XCTAssertEqual(writes, page == before ? 1 : 0)
            }
        }
    }

    func testCloudRenamePreservesOtherPreferences() throws {
        let names = (0...9).map { "<input name='favorite_\($0)' value='A &amp; B'>" }.joined()
        let html = """
            <form method='post'>\(names)
            <input name='enabled' type='checkbox' checked><input name='off' type='checkbox'>
            <input name='disabled' disabled><input name='token' type='hidden' value='kept'>
            <select name='co'><option>one</option><option selected value='2'>two</option></select>
            <textarea name='xu'>line &amp; next</textarea><input name='apply' type='submit' value='Apply'></form>
            """
        let fields = try GalleryRepository.renameFields(html: html, slot: 9, name: "新名称")
        let values = Dictionary(uniqueKeysWithValues: fields)
        XCTAssertEqual(values["favorite_9"], "新名称")
        XCTAssertEqual(values["favorite_0"], "A & B")
        XCTAssertEqual(values["enabled"], "on")
        XCTAssertEqual(values["co"], "2")
        XCTAssertEqual(values["xu"], "line & next")
        XCTAssertEqual(values["token"], "kept")
        XCTAssertNil(values["off"])
        XCTAssertNil(values["disabled"])
        let incomplete = html.replacingOccurrences(of: "favorite_5", with: "other")
        XCTAssertThrowsError(try GalleryRepository.renameFields(html: incomplete, slot: 9, name: "新名称"))
        let tooLong = String(repeating: "x", count: 21)
        XCTAssertThrowsError(try GalleryRepository.renameFields(html: html, slot: 9, name: tooLong))
    }

    func testWholeCookiePaste() throws {
        let junk = String(repeating: "event=123; other=foo; ", count: 250)
        let raw = "\u{feff}Cookie：IPB_MEMBER_ID=42； ipb_pass_hash=fixtureOnly; " + junk + "sk=test_key; sk=test_key"
        let value = try Session.fromCookies(raw)
        XCTAssertEqual(value, Session(member: "42", hash: "fixtureOnly", pass: "", accessKey: "test_key"))
        XCTAssertEqual(Session.pasteStatus(raw).message, "已识别账号和登录密钥 · 站点设置")
        XCTAssertThrowsError(try Session.fromCookies(raw + "; ipb_member_id=43"))
        let missing = Session.pasteStatus("ipb_member_id=42; other=ipb_pass_hash=fixtureOnly")
        XCTAssertTrue(missing.message.contains("ipb_pass_hash"))
    }

    func testDetailColorFallbackAndPastedCookieHeader() throws {
        let list = try XCTUnwrap(CatalogTag("other:full_color", color: 0x3377cc))
        let group = TagGroup(namespace: "other", tags: ["full color", "sample"], colors: ["sample": 0])
        let shown = group.fillingMissingColors(from: [list], palette: ["other:sample": 0xabcdef])
        XCTAssertEqual(shown.colors["full color"], 0x3377cc)
        XCTAssertEqual(shown.colors["sample"], 0)
        XCTAssertTrue(
            TagGroup(namespace: "artist", tags: ["full color"]).fillingMissingColors(from: [list]).colors.isEmpty)
        let session = try Session.fromCookies(
            "Cookie: ipb_member_id=123;\nCookie: ipb_pass_hash=\"abcde123\"; sk=key12")
        XCTAssertEqual(session.member, "123")
        XCTAssertEqual(session.hash, "abcde123")
        XCTAssertEqual(session.accessKey, "key12")
        XCTAssertThrowsError(try Session.fromCookies("ipb_member_id=0; ipb_pass_hash=abcde123"))
        XCTAssertTrue(PictureQuality.standard.subtitle.contains("站点"))
    }

    @MainActor
    func testDownloadPipelineHonorsSingleWorkerAndCacheHits() async throws {
        var results = [Int64]()
        try await DownloadPipeline.run(
            missing: IndexSet([2, 7, 20]), quality: .standard, requested: 1,
            prepare: { page in
                page == 2 ? .cached(0) : .transfer { Int64(page) }
            },
            completed: { results.append($0) }
        )
        XCTAssertEqual(results, [0, 7, 20])
        XCTAssertEqual(DownloadPipeline.workers(quality: .original, requested: 8), 1)
    }

    func testTagDisplayAndSavedQueries() throws {
        let base = try XCTUnwrap(URL(string: "https://e-hentai.org/g/1234/abcdef0123/"))
        let html = """
            <h1 id="gn">Example</h1><div id="gdd"><table><tr><td>Length:</td><td>36 pages</td></tr></table></div>
            <table id="taglist"><tr><td class="tc">language:</td><td>
            <div style="color:#fff;border-color:#333;background:radial-gradient(#333, #19a)"><a>japanese</a></div>
            <a style="color:#abcxyz">unknown</a></td></tr></table>
            """
        let group = try XCTUnwrap(HTMLParser.detail(base: base, html: html).tags.first)
        XCTAssertEqual(group.translations["japanese"], "日语")
        XCTAssertNil(group.translations["unknown"])
        XCTAssertEqual(group.colors, ["japanese": 0x1199aa])
        let query = group.query(for: "japanese")
        XCTAssertEqual(query, #"language:"japanese$""#)
        let item = SavedSearch(query, 2)
        XCTAssertEqual(SavedSearch.read(try JSONEncoder().encode([item, SavedSearch(" ", 0)])), [item])
        XCTAssertTrue(SavedSearch.read(Data("bad".utf8)).isEmpty)
        XCTAssertTrue(SavedSearch("", 2).valid)
        XCTAssertTrue(item.title.hasPrefix(query + " · 排除"))
        XCTAssertTrue(SavedSearch("", GalleryCategory.allMask ^ 2).title.hasPrefix("仅看"))
    }

    func testArchiveOffersDistinguishExplicitlyFreeFromUnknownCosts() {
        let original = ArchiveOption(type: "org", description: "", size: "9.68 MiB", cost: "203 GP")
        XCTAssertEqual(original.kindLabel, "原图归档")
        XCTAssertEqual(original.offer(), "9.68 MiB · 203 GP")
        XCTAssertEqual(original.offer(stacked: true), "9.68 MiB\n203 GP")
        XCTAssertFalse(original.isFree)

        let resample = ArchiveOption(type: "res", description: "", size: "824.1 KiB", cost: " Free! ")
        XCTAssertEqual(resample.kindLabel, "重采样归档")
        XCTAssertEqual(resample.offer(), "824.1 KiB · 免费")
        XCTAssertTrue(resample.isFree)

        for cost in ["费用由站点结算", "17 GP", "10 Credits", "Not free", ""] {
            let offer = ArchiveOption(type: "res", description: "", size: "", cost: cost)
            XCTAssertFalse(offer.isFree)
            XCTAssertEqual(offer.offer(), cost)
        }
    }

    func testCancelledArchiveIsNotShownAsATransferError() throws {
        for status in [ArchiveDownloadStatus.cancelled, .failed("下载已取消。")] {
            let restored = try JSONDecoder().decode(ArchiveDownloadStatus.self, from: JSONEncoder().encode(status))
            XCTAssertTrue(restored.isCancelled)
            XCTAssertFalse(restored.isActive)
        }
        XCTAssertFalse(ArchiveDownloadStatus.failed("网络连接已中断").isCancelled)
        XCTAssertFalse(ArchiveDownloadStatus.completed.isCancelled)
    }

    func testArchiveCallbacksBelongToOneAttemptAndPhase() throws {
        var item = ArchiveDownloadItem(
            id: "site_1_org", galleryKey: "site_1", galleryTitle: "Sample", optionType: "org",
            sizeHint: "", status: .resolving, bytesWritten: 0, totalBytes: 0, fileName: "test.zip",
            addedAt: 1, attemptID: UUID()
        )
        let first = item.taskDescription
        XCTAssertTrue(item.accepts(first, while: .resolving))
        item.status = .failed("已取消下载")
        XCTAssertFalse(item.accepts(first, while: .resolving))
        item.status = .resolving
        item.attemptID = UUID()
        XCTAssertFalse(item.accepts(first, while: .resolving))
        item.status = .downloading
        XCTAssertFalse(item.accepts(first, while: .downloading))
        let restored = try JSONDecoder().decode(ArchiveDownloadItem.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(ArchiveDownloadItem.archiveID(for: item.taskDescription), item.id)
        XCTAssertTrue(restored.accepts(item.taskDescription, while: .downloading))
        item.status = .completed
        XCTAssertFalse(item.accepts(restored.taskDescription, while: .downloading))

        // Older downloads have no attemptID in metadata or taskDescription.
        item.status = .downloading
        item.attemptID = nil
        let legacy = try JSONDecoder().decode(ArchiveDownloadItem.self, from: JSONEncoder().encode(item))
        XCTAssertTrue(legacy.accepts(item.id, while: .downloading))
        XCTAssertFalse(restored.accepts(item.id, while: .downloading))
    }

    func testHistoryPromotionSkipsOnlyUnchangedFirstBook() {
        let a = Gallery(url: "https://e-hentai.org/g/1/0123456789/", title: "A")
        let b = Gallery(url: "https://e-hentai.org/g/2/0123456789/", title: "B")
        let changed = Gallery(url: b.url, title: "B2", pages: 15)
        XCTAssertEqual([Gallery]().promoting(a), [a])
        XCTAssertNil([a, b].promoting(a))
        XCTAssertEqual([a, b].promoting(changed), [changed, a])
        XCTAssertEqual([b, a].promoting(changed), [changed, a])
    }

    func testMissingPagesMatchCanonicalNonemptyFiles() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let store = DownloadStore(directory: base)
        let gallery = Gallery(url: "https://e-hentai.org/g/9/0123456789/", title: "Offline", pages: 5)
        let record = DownloadRecord(gallery: gallery, quality: .standard)
        XCTAssertEqual(Array(store.missingPages(for: record)), [1, 2, 3, 4, 5])
        let dir = store.pageFileURL(gallery: gallery, page: 1, quality: .standard).deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for name in [
            "00001.image", "00004.image", "2.image", "000002.image", "+0003.image", "00006.image", "00005.tmp",
        ] {
            try Data([1]).write(to: dir.appendingPathComponent(name))
        }
        try Data().write(to: dir.appendingPathComponent("00002.image"))
        try FileManager.default.createDirectory(
            at: dir.appendingPathComponent("00005.image"), withIntermediateDirectories: false)
        XCTAssertEqual(Array(store.missingPages(for: record)), [2, 3, 5])
        XCTAssertEqual(store.downloadedCount(for: record), 2)
        XCTAssertEqual(store.downloadedCount(for: DownloadRecord(gallery: gallery, quality: .original)), 0)
    }

    func testGalleryLinksKeepOriginAndTokenAfterNormalization() throws {
        let base = try XCTUnwrap(URL(string: "https://exhentai.org/"))
        let html = """
            <div class="itg"><div class="gl1t"><a href="https://bad.invalid/g/4/0123456789/">bad</a>
            <a href="/g/42/abcde12345/?p=1#top">Good</a></div></div>
            """
        let gallery = try XCTUnwrap(HTMLParser.catalog(base: base, html: html).galleries.first)
        XCTAssertEqual(gallery.url, "https://exhentai.org/g/42/abcde12345/")
        XCTAssertEqual(gallery.key, "exhentai.org_42")
        XCTAssertEqual(favoriteEndpoint(for: gallery)?.queryValue(for: "t"), "abcde12345")
        XCTAssertNil(favoriteEndpoint(for: Gallery(url: "https://bad.invalid/g/42/abcde12345/", title: "bad")))
    }

    func testBrowseStateSnapshotsAndFailuresPreservePaging() {
        let request = CatalogRequest(site: .public)
        let url = request.url().appendingQueryItem(name: "next", value: "32")
        let item = Catalog(
            galleries: [], url: url, first: nil, previous: nil, next: nil,
            last: nil, folders: [], resultCount: "")
        let previous = BrowseState(
            request: request, pages: [1: request.url()], appendingMore: true, scrollResetToken: 2)
        let loading = previous.replacingResult(LoadState(busy: true))
        XCTAssertFalse(loading.appendingMore)
        XCTAssertEqual(loading.scrollResetToken, 2)
        let cached = previous.showing(item, page: 2, busy: true)
        let live = previous.showing(item, page: 2)
        let switched = live.switching(to: CatalogRequest(site: .private)).replacingResult(LoadState(busy: true))
        XCTAssertNil(switched.result.value)
        XCTAssertTrue(switched.pages.isEmpty)
        XCTAssertEqual(switched.scrollResetToken, live.scrollResetToken)
        XCTAssertNil(switched.replacingResult(LoadState(error: "offline")).result.value)
        XCTAssertEqual(switched.showing(item, page: 1).result.value, item)
        XCTAssertNil(live.switching(to: CatalogRequest(site: .public, channel: .cloud)).result.value)
        XCTAssertTrue(cached.result.busy)
        XCTAssertFalse(live.result.busy)
        XCTAssertEqual(live.scrollResetToken, cached.scrollResetToken)
        XCTAssertEqual(live.activeVisiblePage, 2)
        XCTAssertEqual(live.pages, [1: request.url(), 2: url])
        XCTAssertEqual(live.pageStarts, [PageBoundary(startIndex: 0, page: 2)])
        let failed = live.replacingResult(LoadState(value: item, error: "Retry"))
        XCTAssertEqual(failed.result.value, item)
        XCTAssertEqual(failed.pages, live.pages)
        XCTAssertEqual(failed.scrollResetToken, live.scrollResetToken)
    }

    func testRankingAndChannelChangesNeverPresentThePreviousFeed() {
        let old = CatalogRequest(site: .public, channel: .top, toplist: "15")
        let value = Catalog(
            galleries: [Gallery(url: "https://e-hentai.org/g/1/0123456789/", title: "Old")],
            url: old.url(), first: nil, previous: nil, next: nil, last: nil, folders: [], resultCount: "")
        let loaded = BrowseState(request: old).showing(value, page: 1)
        for request in [
            CatalogRequest(site: .public, channel: .popular),
            CatalogRequest(site: .public, channel: .top, toplist: "11"),
        ] {
            let pending = loaded.switching(to: request).replacingResult(LoadState(busy: true))
            XCTAssertNil(pending.result.value)
            XCTAssertTrue(pending.pages.isEmpty)
            XCTAssertEqual(pending.request, request)
        }
    }

    func testNewSearchDropsPreviousResultsAndCursor() throws {
        let request = CatalogRequest(site: .public, query: "landscape")
        let cursor = request.url().appendingQueryItem(name: "next", value: "320")
        let page = Catalog(
            galleries: [Gallery(url: "https://e-hentai.org/g/320/0123456789/", title: "First")],
            url: cursor, first: nil, previous: nil, next: nil, last: nil, folders: [], resultCount: ""
        )
        let previous = BrowseState(request: request).showing(page, page: 2)
        let saved = SavedSearch("  天空 & 海  ", 2)
        let next = CatalogRequest(site: .public, query: saved.query, exclude: saved.exclude)
        let pending = previous.switching(to: next).replacingResult(LoadState(busy: true))
        XCTAssertNil(pending.result.value)
        XCTAssertTrue(pending.pages.isEmpty)
        XCTAssertEqual(pending.activeVisiblePage, 1)
        XCTAssertEqual(pending.request.url().queryValue(for: "f_search"), "天空 & 海")
        XCTAssertEqual(pending.request.url().queryValue(for: "f_cats"), "2")
        XCTAssertNil(pending.request.url().queryValue(for: "next"))
        XCTAssertNil(previous.switching(to: CatalogRequest(site: .public, query: "mountain")).result.value)
        XCTAssertNil(previous.switching(to: CatalogRequest(site: .public, query: "landscape", exclude: 2)).result.value)
        XCTAssertNil(previous.switching(to: CatalogRequest(site: .public)).result.value)
    }

    func testCloudSortAndCursor() throws {
        var request = CatalogRequest(site: .public, channel: .cloud, query: "art", folder: 2)
        XCTAssertEqual(request.url().query, "f_search=art&favcat=2&inline_set=fs_f")
        request.sortByPosted = true
        XCTAssertEqual(request.url().query, "f_search=art&favcat=2&inline_set=fs_p")
        let html = """
            <div class="itg"><div class="gl1t"><a href="/g/123/abcdef1234/"><span class="glink">Example</span></a></div></div>
            <a id="dnext" href="/favorites.php?next=20&amp;inline_set=fs_f">Next</a>
            """
        let catalog = try HTMLParser.catalog(base: request.url(), html: html)
        XCTAssertEqual(catalog.next?.query, "next=20&inline_set=fs_p")
        XCTAssertNil(CatalogRequest(site: .public).url().query)
    }

    func testConcurrentCoverLoadsReuseDecodedImage() async throws {
        let cache = ImageCache()
        let url = "https://example.invalid/\(UUID().uuidString)"
        let file = cache.coverDirectory.appendingPathComponent("\(sha256Hex(url)).img")
        let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
        try XCTUnwrap(Data(base64Encoded: png)).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let network = NetworkClient()
        let session = Session()
        async let warm = cache.loadCover(urlString: url, network: network, session: session, priority: .utility)
        async let visible = cache.loadCover(urlString: url, network: network, session: session)
        let (first, second) = await (warm, visible)
        XCTAssertNotNil(first)
        XCTAssertTrue(first === second)
        XCTAssertTrue(cache.cachedCover(urlString: url, maxPixelSize: 240) === first)
    }

    func testHTMLDocumentEntitiesAndLineBreaks() {
        let html = #"""
            <div id="root">
                <p class="lead">Cats &amp; Dogs &#39;2026&#39; &#x3042;</p>
                <div class="c6">Line 1<br>Line 2<br/>Line 3</div>
                <script>var x = "<div>ignored</div>";</script>
            </div>
            """#
        let doc = HTMLDocument.parse(html)
        XCTAssertEqual(doc.first(class: "lead")?.text, "Cats & Dogs '2026' あ")
        XCTAssertEqual(doc.first(class: "c6")?.textWithLineBreaks, "Line 1\nLine 2\nLine 3")
        XCTAssertFalse(doc.text.contains("ignored"))
    }

    func testRankingKeepsPublicFeedButUsesSelectedGallerySite() {
        let request = CatalogRequest(site: .private, channel: .top)
        XCTAssertEqual(request.url().host, Site.public.host)
        let item = Gallery(url: "https://e-hentai.org/g/123/abcdef1234/", title: "Sample", pages: 226)
        let ranked = item.forRanking(on: request.site)
        XCTAssertEqual(ranked.url, "https://exhentai.org/g/123/abcdef1234/")
        XCTAssertEqual(ranked.key, "exhentai.org_123")
        XCTAssertEqual(ranked.pages, 226)
        XCTAssertEqual(ranked.forRanking(on: .public), item)
        XCTAssertEqual(item.forRanking(on: nil), item)
        XCTAssertEqual(favoriteEndpoint(for: ranked)?.host, Site.private.host)
    }

    func testGalleryAddressValidation() {
        XCTAssertEqual(
            galleryAddress("https://e-hentai.org/g/123456/abcdef0123/?p=2#top")?.absoluteString,
            "https://e-hentai.org/g/123456/abcdef0123/"
        )
        XCTAssertEqual(
            galleryAddress("https://exhentai.org/g/999999/0123456789")?.absoluteString,
            "https://exhentai.org/g/999999/0123456789/"
        )
        XCTAssertNil(galleryAddress("http://e-hentai.org/g/123456/abcdef0123/"))
        XCTAssertNil(galleryAddress("https://evil.example/g/123456/abcdef0123/"))
        XCTAssertNil(galleryAddress("https://e-hentai.org/g/123456/short/"))
    }

    func testSessionCookiesAndExHentaiScoping() throws {
        let session = try Session.fromCookies(
            "ipb_member_id=424242; ipb_pass_hash=abcd1234efgh5678; igneous=pass999; sk=key123")
        XCTAssertTrue(session.connected)
        XCTAssertTrue(session.privateReady)

        let ehHeader = session.cookieHeader(for: URL(string: "https://e-hentai.org/")!)
        XCTAssertNotNil(ehHeader)
        XCTAssertFalse(ehHeader!.contains("igneous="))
        XCTAssertTrue(ehHeader!.contains("ipb_member_id=424242"))

        let exHeader = session.cookieHeader(for: URL(string: "https://exhentai.org/")!)
        XCTAssertNotNil(exHeader)
        XCTAssertTrue(exHeader!.contains("igneous=pass999"))

        XCTAssertNil(session.cookieHeader(for: URL(string: "https://example.com/")!))
    }

    func testPublicIPLiteralFiltering() {
        XCTAssertTrue(isPublicIPLiteral("8.8.8.8"))
        XCTAssertTrue(isPublicIPLiteral("1.1.1.1"))
        XCTAssertFalse(isPublicIPLiteral("127.0.0.1"))
        XCTAssertFalse(isPublicIPLiteral("10.0.0.1"))
        XCTAssertFalse(isPublicIPLiteral("192.168.1.5"))
        XCTAssertFalse(isPublicIPLiteral("169.254.1.1"))
        XCTAssertFalse(isPublicIPLiteral("::1"))
        XCTAssertFalse(isPublicIPLiteral("fc00::1"))
    }

    func testCatalogHTMLParsing() throws {
        let base = URL(string: "https://e-hentai.org/")!
        let html = #"""
            <div class="searchtext">Found 42 results.</div>
            <table class="itg">
              <tr>
                <td class="gl1c"><div class="cn">Manga</div></td>
                <td class="gl2c">
                  <div class="glthumb"><img data-src="https://ehgt.org/t/aa/bb/cover.jpg" /></div>
                  <div id="posted_1001">2026-12-01 12:00</div>
                  <div class="ir" style="background-position: -16px -1px"></div>
                </td>
                <td class="gl3c">
                  <a href="https://e-hentai.org/g/1001/abcdef0123/">
                    <div class="glink">[Artist] Sample Book &amp; More</div>
                  </a>
                  <div class="gtw" title="artist:example" style="color:#f1f1f1;border-color:#5f0000;background:radial-gradient(#5f0000,#7F0000) !important"></div>
                  <div class="gt" title="language:chinese">chinese</div>
                </td>
                <td class="gl4c"><div>64 pages</div></td>
              </tr>
            </table>
            <a id="dnext" href="https://e-hentai.org/?next=1001">Next</a>
            """#

        let catalog = try HTMLParser.catalog(base: base, html: html)
        XCTAssertEqual(catalog.galleries.count, 1)
        let g = catalog.galleries[0]
        XCTAssertEqual(g.gid, "1001")
        XCTAssertEqual(g.title, "[Artist] Sample Book & More")
        XCTAssertEqual(g.categoryLabel, "漫画")
        XCTAssertEqual(g.languageLabel, "中文")
        XCTAssertEqual(g.highlights, [0x7F0000])
        XCTAssertEqual(g.pages, 64)
        XCTAssertEqual(g.rating, "4.0")
        XCTAssertEqual(catalog.next?.absoluteString, "https://e-hentai.org/?next=1001")
    }

    func testDetailHTMLParsing() throws {
        let base = URL(string: "https://e-hentai.org/g/1001/abcdef0123/")!
        let html = #"""
            <h1 id="gn">Sample Gallery</h1>
            <h1 id="gj">サンプル</h1>
            <div id="gd1"><div style="background:transparent url(https://ehgt.org/t/aa/bb/cover.jpg) 0 0 no-repeat"></div></div>
            <div id="gdc"><div class="cs">Doujinshi</div></div>
            <div id="gdn"><a href="#">CatUploader</a></div>
            <div id="gdd"><table>
              <tr><td>Posted:</td><td>2026-12-10 08:30</td></tr>
              <tr><td>Language:</td><td>Chinese TR</td></tr>
              <tr><td>File Size:</td><td>128.4 MiB</td></tr>
              <tr><td>Length:</td><td>40 pages</td></tr>
            </table></div>
            <div id="rating_label">Average: 4.85</div>
            <div id="rating_count">312</div>
            <div id="favcount">120 times</div>
            <div id="taglist"><table>
              <tr><td class="tc">artist:</td><td><a href="#">neko_sensei</a></td></tr>
            </table></div>
            <div id="gdt">
              <a href="https://e-hentai.org/s/1122334455/1001-1">
                <div style="width:100px; height:140px; background:transparent url(https://ehgt.org/m/sheet.jpg) -200px 0px no-repeat"></div>
              </a>
            </div>
            <div id="cdiv">
              <div class="c1">
                <div class="c3">Posted on 10 December 2026 by <a href="#">ReaderOne</a></div>
                <div class="c6">Great artwork!<br>Loved page 12.</div>
              </div>
            </div>
            <script>popUp('https://e-hentai.org/archiver.php?gid=1001&amp;token=abcdef0123&amp;or=xyz', 480, 320)</script>
            """#

        let detail = try HTMLParser.detail(base: base, html: html)
        XCTAssertEqual(detail.gallery.title, "Sample Gallery")
        XCTAssertEqual(detail.originalTitle, "サンプル")
        XCTAssertEqual(detail.uploader, "CatUploader")
        XCTAssertEqual(detail.size, "128.4 MiB")
        XCTAssertEqual(detail.favoritedCount, "120 次")
        XCTAssertFalse(detail.isCloudFavorite)
        let saved = html + "<a id='favoritelink'>精选画师</a>"
        let unsaved = html + "<a id='favoritelink'>Add to Favorites</a>"
        XCTAssertTrue(try HTMLParser.detail(base: base, html: saved).isCloudFavorite)
        XCTAssertFalse(try HTMLParser.detail(base: base, html: unsaved).isCloudFavorite)
        XCTAssertEqual(detail.tags.first?.namespace, "artist")
        XCTAssertEqual(detail.tags.first?.tags, ["neko_sensei"])
        XCTAssertEqual(detail.comments.first?.author, "ReaderOne")
        XCTAssertEqual(detail.comments.first?.text, "Great artwork!\nLoved page 12.")
        XCTAssertEqual(detail.previews[1]?.sprite, SpriteRect(x: 200, y: 0, width: 100, height: 140))
        XCTAssertNotNil(detail.archive)
    }

    func testLanguageTokenHelpers() {
        XCTAssertEqual(extractLanguageToken(from: "artist:neko language:chinese"), "chinese")
        XCTAssertEqual(
            applyLanguageToken(to: "artist:neko language:chinese", language: "japanese"),
            "artist:neko language:japanese")
        XCTAssertEqual(applyLanguageToken(to: "language:english", language: nil), "")
    }

    func testReaderPageOrderAndRetryRules() {
        XCTAssertEqual(readerPageOrder(page: 3, total: 10, stride: 1, ahead: 3, backwards: false), [3, 4, 5, 6, 2])
        XCTAssertEqual(readerPageOrder(page: 5, total: 10, stride: 2, ahead: 2, backwards: false), [5, 6, 7, 8, 4])
        XCTAssertEqual(readerPageOrder(page: 1, total: 0, stride: 2, ahead: 4, backwards: false), [])
        XCTAssertEqual(readerPageOrder(page: 99, total: 10, stride: 2, ahead: 2, backwards: true), [10, 9, 8, 7])

        let now = Date()
        XCTAssertTrue(
            shouldAutoRetryPrefetch(errorMessage: "连接超时", attempts: 0, now: now, nextRetryAt: now, urgent: true))
        XCTAssertFalse(
            shouldAutoRetryPrefetch(errorMessage: "图片配额已用完", attempts: 0, now: now, nextRetryAt: now, urgent: true))
    }

    func testRandomizedReaderModeSwitchingAndSpreadInvariants() {
        // Deterministic PRNG for reproducible fuzzing across 2,000+ random transitions.
        var rngState: UInt64 = 0xC47_2026_1213
        func nextRand(_ upper: Int) -> Int {
            rngState = rngState &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((rngState >> 33) % UInt64(max(1, upper)))
        }

        let modes = ReadingMode.allCases
        for totalPages in [0, 1, 2, 3, 19, 20, 21, 500] {
            let safeTotal = max(1, totalPages)
            var currentPage = 1
            var currentMode: ReadingMode = .single

            for _ in 0..<300 {
                let action = nextRand(5)
                switch action {
                case 0:
                    // Random reading mode switch (e.g. Single -> Double RTL -> Scroll -> Double LTR)
                    currentMode = modes[nextRand(modes.count)]
                case 1:
                    // Step forward or backward
                    let delta = nextRand(2) == 0 ? 1 : -1
                    if let dest = readerStepPage(
                        current: currentPage, delta: delta, totalPages: totalPages, mode: currentMode)
                    {
                        XCTAssertTrue((1...safeTotal).contains(dest))
                        currentPage = dest
                    }
                case 2:
                    // Jump to an arbitrary (even out-of-bounds) page
                    let rawTarget = nextRand(safeTotal + 10) - 4
                    currentPage = min(max(1, rawTarget), safeTotal)
                case 3:
                    // Simulate swiping to an arbitrary visual slot (including stale out-of-bounds slot)
                    let count = readerSpreadCount(totalPages: totalPages, mode: currentMode)
                    let rawSlot = nextRand(count + 6) - 2
                    let spread = readerSpread(atVisualSlot: rawSlot, totalPages: totalPages, mode: currentMode)
                    XCTAssertFalse(spread.visualPages.isEmpty)
                    XCTAssertTrue(
                        spread.firstPage >= 1 && spread.lastPage <= safeTotal && spread.firstPage <= spread.lastPage)
                    if currentMode == .rightToLeft && spread.visualPages.count == 2 {
                        XCTAssertEqual(spread.visualPages, [spread.lastPage, spread.firstPage])
                    } else {
                        XCTAssertEqual(spread.visualPages, Array(spread.firstPage...spread.lastPage))
                    }
                    if currentPage < spread.firstPage || currentPage > spread.lastPage {
                        currentPage = spread.firstPage
                    }
                default:
                    // Verify visualSlot <-> logicalSpread bijection & prefetch order safety
                    let count = readerSpreadCount(totalPages: totalPages, mode: currentMode)
                    let logical = readerLogicalSpreadIndex(for: currentPage, totalPages: totalPages, mode: currentMode)
                    let slot = readerVisualSlot(forLogicalSpread: logical, spreadCount: count, mode: currentMode)
                    let roundTrip = readerLogicalSpread(forVisualSlot: slot, spreadCount: count, mode: currentMode)
                    XCTAssertEqual(roundTrip, logical)
                    let spread = readerSpread(atVisualSlot: slot, totalPages: totalPages, mode: currentMode)
                    XCTAssertTrue(spread.visualPages.contains(currentPage))
                    let order = readerPageOrder(
                        page: currentPage,
                        total: safeTotal,
                        stride: readerStride(for: currentMode),
                        ahead: 6,
                        backwards: nextRand(2) == 0
                    )
                    XCTAssertEqual(order.first, currentPage)
                    XCTAssertTrue(order.allSatisfy { (1...safeTotal).contains($0) })
                }
            }
        }
    }

    func testShortUpdateSummary() {
        let body = "## 更新\r\n- 支持续读\n- 修复翻页\n说明\n<details>\n- 校验值\n</details>"
        XCTAssertEqual(AppUpdater.summary(body), "• 支持续读\n• 修复翻页")
        XCTAssertEqual(AppUpdater.summary("一\n二\n三\n四\n五"), "一\n二\n三\n四")
        XCTAssertEqual(AppUpdater.summary(String(repeating: "🪴", count: 60)).count, 56)
    }

    func testSemVerComparison() {
        XCTAssertTrue(AppUpdater.isNewer(current: "2.1.3", latest: "2.2.0"))
        XCTAssertTrue(AppUpdater.isNewer(current: "2.1.3-beta.1", latest: "2.1.3"))
        XCTAssertFalse(AppUpdater.isNewer(current: "2.1.3", latest: "2.1.3"))
        XCTAssertEqual(AppUpdater.isNewer(current: "2.2.0", latest: "2.1.9"), false)
    }

    func testPreferencesBackwardCompatDecoding() throws {
        let legacyJSON = #"{"site":"Private","mode":"RightToLeft","quality":"Preferred"}"#
        let decoded = try JSONDecoder().decode(Preferences.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.site, .private)
        XCTAssertEqual(decoded.mode, .rightToLeft)
        XCTAssertEqual(decoded.quality, .preferred)
        XCTAssertEqual(decoded.pageTurn, .slide)
        XCTAssertEqual(decoded.tapZoneFlip, true)
        XCTAssertEqual(decoded.continuousScroll, true)

        let explicitPagedJSON = #"{"continuousScroll":false}"#
        let pagedDecoded = try JSONDecoder().decode(Preferences.self, from: Data(explicitPagedJSON.utf8))
        XCTAssertEqual(pagedDecoded.continuousScroll, false)
    }

    func testPageBoundariesAndCatalogMerging() {
        let boundaries = [
            PageBoundary(startIndex: 0, page: 5),
            PageBoundary(startIndex: 25, page: 6),
            PageBoundary(startIndex: 48, page: 7),
        ]
        XCTAssertEqual(boundaries.pageNumber(forItemIndex: 0, fallback: 1), 5)
        XCTAssertEqual(boundaries.pageNumber(forItemIndex: 24, fallback: 1), 5)
        XCTAssertEqual(boundaries.pageNumber(forItemIndex: 25, fallback: 1), 6)
        XCTAssertEqual(boundaries.pageNumber(forItemIndex: 47, fallback: 1), 6)
        XCTAssertEqual(boundaries.pageNumber(forItemIndex: 48, fallback: 1), 7)
        XCTAssertEqual([PageBoundary]().pageNumber(forItemIndex: 10, fallback: 3), 3)

        let adjusted = boundaries.adjustingForRemoval(at: 10)
        XCTAssertEqual(
            adjusted,
            [
                PageBoundary(startIndex: 0, page: 5),
                PageBoundary(startIndex: 24, page: 6),
                PageBoundary(startIndex: 47, page: 7),
            ])

        let g1 = Gallery(url: "https://e-hentai.org/g/1001/abcdef0123/", title: "One")
        let g2 = Gallery(url: "https://e-hentai.org/g/1002/abcdef0123/", title: "Two")
        let g3 = Gallery(url: "https://e-hentai.org/g/1003/abcdef0123/", title: "Three")
        let page1URL = URL(string: "https://e-hentai.org/")!
        let page2URL = URL(string: "https://e-hentai.org/?next=1002")!
        let page3URL = URL(string: "https://e-hentai.org/?next=1003")!
        let lastURL = URL(string: "https://e-hentai.org/?prev=1")!

        let cat1 = Catalog(
            galleries: [g1, g2],
            url: page1URL,
            first: page1URL,
            previous: nil,
            next: page2URL,
            last: nil,
            folders: [],
            resultCount: "Found 3 results."
        )
        let cat2 = Catalog(
            galleries: [g2, g3],  // g2 is duplicate
            url: page2URL,
            first: page1URL,
            previous: page1URL,
            next: page3URL,
            last: lastURL,
            folders: [],
            resultCount: ""
        )

        let merged = cat1.mergingNext(cat2)
        XCTAssertEqual(merged.startIndex, 2)
        XCTAssertEqual(merged.added.map(\.gid), ["1003"])
        XCTAssertEqual(merged.catalog.galleries.map(\.gid), ["1001", "1002", "1003"])
        XCTAssertEqual(merged.catalog.url, page1URL)
        XCTAssertEqual(merged.catalog.first, page1URL)
        XCTAssertNil(merged.catalog.previous)
        XCTAssertEqual(merged.catalog.next, page3URL)
        XCTAssertEqual(merged.catalog.last, lastURL)
        XCTAssertEqual(merged.catalog.resultCount, "Found 3 results.")
    }

    func testContinuousGridStopsOnRepeatedCursor() throws {
        let first = try XCTUnwrap(URL(string: "https://example.org/?page=1"))
        let second = try XCTUnwrap(URL(string: "https://example.org/?page=2"))
        func page(_ url: URL, next: URL) -> Catalog {
            Catalog(
                galleries: [], url: url, first: first, previous: nil, next: next, last: nil, folders: [],
                resultCount: "")
        }
        let base = page(first, next: second)
        XCTAssertNil(base.mergingNext(page(second, next: second)).catalog.next)
        XCTAssertNil(base.mergingNext(page(second, next: first)).catalog.next)
    }

    func testExact509QuotaGifDetectionDoesNotFalseTriggerOnNormalFilenames() throws {
        let base = URL(string: "https://e-hentai.org/s/abcdef1234/1001-1")!
        let pixivHTML = #"<img id="img" src="https://1.2.3.4/h/abc/125098312_p0.jpg" />"#
        let dateHTML = #"<img id="img" src="https://1.2.3.4/h/abc/20250915_01.png" />"#
        let parsed1 = try HTMLParser.image(base: base, html: pixivHTML)
        let parsed2 = try HTMLParser.image(base: base, html: dateHTML)
        XCTAssertEqual(parsed1.image.lastPathComponent, "125098312_p0.jpg")
        XCTAssertEqual(parsed2.image.lastPathComponent, "20250915_01.png")

        let quota509 = #"<img id="img" src="https://ehgt.org/g/509.gif" />"#
        let quota509s = #"<img id="img" src="https://s.exhentai.org/img/509s.gif" />"#
        XCTAssertThrowsError(try HTMLParser.image(base: base, html: quota509))
        XCTAssertThrowsError(try HTMLParser.image(base: base, html: quota509s))
    }

    func testZipWriterProducesValidArchive() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let sampleFile = tmpDir.appendingPathComponent("00001.jpg")
        let jpegBytes = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46])
        try jpegBytes.write(to: sampleFile)

        let outZip = tmpDir.appendingPathComponent("test.cbz")
        try ZipWriter.write(entries: [.init(filename: "00001.jpg", fileURL: sampleFile)], to: outZip)

        let archive = try Data(contentsOf: outZip)
        XCTAssertGreaterThan(archive.count, 60)
        // Verify PK0304 local header magic
        XCTAssertEqual([UInt8](archive.prefix(4)), [0x50, 0x4B, 0x03, 0x04])
        // Verify EOCD signature exists near end
        let eocdSig = Data([0x50, 0x4B, 0x05, 0x06])
        XCTAssertNotNil(archive.range(of: eocdSig))
    }

    func testCatalogPageCountDoesNotConcatenatePostedTime() throws {
        let base = URL(string: "https://e-hentai.org/")!
        let html = """
            <html><body><div class="itg gltc">
              <div class="gl1t">
                <a href="https://e-hentai.org/g/123456/abcdef1234/"><div class="glink">Sample Book</div></a>
                <div class="gl5t">
                  <div><div class="cs">Doujinshi</div><div id="posted_123456">2026-12-13 22:30</div></div>
                  <div><div class="ir" style="background-position:0px -1px"></div><div>145 pages</div></div>
                </div>
              </div>
            </div></body></html>
            """
        let catalog = try HTMLParser.catalog(base: base, html: html)
        XCTAssertEqual(catalog.galleries.count, 1)
        XCTAssertEqual(catalog.galleries[0].pages, 145)
        XCTAssertEqual(catalog.galleries[0].posted, "2026-12-13 22:30")
    }
}

extension CatViewerCoreTests {
    private func favoritePopup(saved: Bool, note: String = "") -> String {
        let remove = saved ? "<input name='favcat' value='favdel'>" : ""
        return """
            <form id="galpop">
              <input type="radio" name="favcat" value="0" id="fav0" checked="checked">
              <label for="fav0">默认</label>
              \(remove)
              <textarea name="favnote">\(note)</textarea>
            </form>
            """
    }

    func testCloudFavoriteIgnoresUnrelatedPostFormAndReadsBackOnce() async throws {
        var requests: [String] = []
        try await GalleryRepository.submitFavorite(slot: 0, note: "A  & B\nlogged in") { form in
            if let form {
                requests.append("POST")
                XCTAssertEqual(Dictionary(uniqueKeysWithValues: form)["favcat"], "0")
                return "<form id='close'></form><script>window.close()</script>"
            }
            requests.append("GET")
            return self.favoritePopup(saved: true, note: "A  &amp; B\r\nlogged in")
        }
        XCTAssertEqual(requests, ["POST", "GET"])
    }

    func testCloudFavoriteRemovalWithDefaultRadioStillChecked() async throws {
        try await GalleryRepository.submitFavorite(slot: nil, note: "ignored") { form in
            if let form {
                let fields = Dictionary(uniqueKeysWithValues: form)
                XCTAssertEqual(fields["favcat"], "favdel")
                XCTAssertEqual(fields["favnote"], "")
                return ""
            }
            return self.favoritePopup(saved: false)
        }
    }

    func testCloudFavoriteRejectsWrongCategoryAndUnchangedNote() async {
        for slot in [0, 2] {
            do {
                try await GalleryRepository.submitFavorite(slot: slot, note: "新备注") { form in
                    form == nil ? self.favoritePopup(saved: true, note: "旧备注") : "OK"
                }
                XCTFail("Incorrect server state must not be reported as saved")
            } catch {
                XCTAssertTrue(error.userMessage.contains(slot == 0 ? "备注" : "收藏状态"))
            }
        }
    }

    func testCloudFavoriteUnknownReadbackDoesNotResubmitOrBlameLogin() async {
        var writes = 0
        do {
            try await GalleryRepository.submitFavorite(slot: 1, note: "") { form in
                if form != nil { writes += 1 }
                return "<form></form>"
            }
            XCTFail("Unconfirmed state must not be reported as saved")
        } catch {
            XCTAssertTrue(error.userMessage.contains("暂时无法确认"))
            XCTAssertFalse(error.userMessage.contains("登录"))
        }
        XCTAssertEqual(writes, 1)
    }

    func testCloudFavoriteAmbiguousSelectionIsNotRemoval() {
        let html = favoritePopup(saved: true).replacingOccurrences(of: "checked=\"checked\"", with: "")
        XCTAssertThrowsError(try HTMLParser.favoriteOptions(html: html))
    }
}

extension CatViewerCoreTests {
    private func cloudList(_ ids: [Int], folder: Int? = nil, posted: Bool = false) -> BrowseState {
        let request = CatalogRequest(site: .public, channel: .cloud, folder: folder, sortByPosted: posted)
        let items = ids.map { Gallery(url: "https://e-hentai.org/g/\($0)/0123456789/", title: "Book \($0)") }
        let page = Catalog(
            galleries: items, url: request.url(), first: nil, previous: nil,
            next: request.url().appendingQueryItem(name: "next", value: "4"),
            last: nil, folders: [], resultCount: "4"
        )
        return BrowseState(request: request, scrollResetToken: 10).showing(page, page: 1)
    }

    func testCloudRemovalKeepsLoadedPagesAndVisiblePage() throws {
        var state = cloudList([1, 2, 3, 4])
        state.activeVisiblePage = 2
        state.pageStarts.append(PageBoundary(startIndex: 2, page: 2))
        let old = try XCTUnwrap(state.result.value)
        state.pages[2] = old.next
        XCTAssertEqual(state.applyFavoriteChange(old.galleries[0], previousSlot: 0, slot: nil), .current)
        XCTAssertEqual(state.result.value?.galleries.map(\.gid), ["2", "3", "4"])
        XCTAssertEqual(state.pageStarts, [PageBoundary(startIndex: 0, page: 1), PageBoundary(startIndex: 1, page: 2)])
        XCTAssertEqual(state.activeVisiblePage, 2)
        XCTAssertEqual(state.scrollResetToken, 11)
        XCTAssertEqual(state.pages[2], old.next)
        XCTAssertEqual(state.result.value?.next, old.next)
    }

    func testFolderStripSnapsToCompleteSlots() {
        for width: CGFloat in [145, 246, 350, 666, 942, 1300] {
            for minimum: CGFloat in [100, 145, 220] {
                let layout = FolderStripLayout(width: width, count: 10, minimum: minimum)
                XCTAssertEqual(CGFloat(layout.visible) * layout.stride - layout.gap, width, accuracy: 0.01)
                XCTAssertEqual(layout.origin(near: -300), 0)
                XCTAssertEqual(layout.origin(near: 9999), layout.maximum)
                for slot in 0..<10 {
                    for x: CGFloat in [0, 300, 1000] {
                        let start = layout.origin(near: x, revealing: slot)
                        XCTAssertTrue((start..<(start + layout.visible)).contains(slot))
                        XCTAssertEqual(layout.origin(near: CGFloat(start) * layout.stride), start)
                    }
                }
            }
        }
    }

    func testFolderChangeOnlyRemovesFromPreviousFolder() throws {
        var all = cloudList([1, 2, 3])
        var old = cloudList([1, 2], folder: 1)
        var other = cloudList([3], folder: 3)
        var new = cloudList([], folder: 2, posted: true)
        let book = try XCTUnwrap(all.result.value?.galleries.first)
        XCTAssertEqual(old.applyFavoriteChange(book, previousSlot: 1, slot: 2), .current)
        XCTAssertEqual(old.result.value?.galleries.map(\.gid), ["2"])
        XCTAssertEqual(all.applyFavoriteChange(book, previousSlot: 1, slot: 2), .current)
        XCTAssertEqual(all.result.value?.galleries.map(\.gid), ["1", "2", "3"])
        XCTAssertEqual(other.applyFavoriteChange(book, previousSlot: 1, slot: 2), .current)
        XCTAssertEqual(other.result.value?.galleries.map(\.gid), ["3"])
        XCTAssertEqual(new.applyFavoriteChange(book, previousSlot: 1, slot: 2), .reload)
        XCTAssertTrue(new.result.value?.galleries.isEmpty == true)
    }

    func testCloudRevalidationCannotReplaceNewerPaginationOrNavigation() throws {
        var state = cloudList([1, 2], posted: true)
        let fresh = try XCTUnwrap(cloudList([1, 3, 2], posted: true).result.value)
        XCTAssertEqual(state.applyFavoriteChange(fresh.galleries[1], previousSlot: nil, slot: 0), .reload)
        let original = state
        let updated = try XCTUnwrap(state.replacingCloudPage(fresh, ifUnchangedFrom: original))
        XCTAssertEqual(updated.result.value?.galleries.map(\.gid), ["1", "3", "2"])
        XCTAssertEqual(updated.scrollResetToken, original.scrollResetToken)
        state.request.sortByPosted = false
        XCTAssertNil(state.replacingCloudPage(fresh, ifUnchangedFrom: original))
        state = original
        state.appendingMore = true
        XCTAssertNil(state.replacingCloudPage(fresh, ifUnchangedFrom: original))
        state.appendingMore = false
        state.pageStarts.append(PageBoundary(startIndex: 1, page: 2))
        XCTAssertEqual(state.applyFavoriteChange(fresh.galleries[1], previousSlot: nil, slot: 0), .pullToRefresh)
        XCTAssertNil(state.replacingCloudPage(fresh, ifUnchangedFrom: original))
        XCTAssertEqual(state.result.value, original.result.value)
    }
}

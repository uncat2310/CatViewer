import CryptoKit
import SwiftUI
import XCTest

@testable import CatViewer

final class CatalogParityTests: XCTestCase {
    func testFavoritePopupDoesNotMixFolderRows() throws {
        let options = try HTMLParser.favoriteOptions(
            html: """
                <form><div class="nosel">
                  <div><div><input name="favcat" value="0" checked></div></div>
                  <div><div><input name="favcat" value="2"></div><div></div><div>NTR</div><div class="c"></div></div>
                  <div><input id="f4" name="favcat" value="4"><label for="f4">A &amp; B</label></div>
                </div><textarea name="favnote">note</textarea></form>
                """)
        let sorted = options.folders.sorted(by: FavoriteFolder.namedFirst)
        XCTAssertEqual(sorted.map(\.displayName), ["NTR", "A & B", "收藏夹 1"])
        XCTAssertEqual(sorted.map(\.slot), [2, 4, 0])
        XCTAssertNil(options.selected)
        XCTAssertEqual(options.note, "note")
    }

    func testRenamingKeepsCloudPageAndSelection() throws {
        var pages = CatalogPages()
        let url = try XCTUnwrap(URL(string: "https://e-hentai.org/favorites.php?favcat=9"))
        let gallery = Gallery(url: "https://e-hentai.org/g/42/abcde12345/", title: "Fixture")
        let catalog = Catalog(
            galleries: [gallery], url: url, first: nil, previous: nil, next: nil, last: nil,
            folders: [FavoriteFolder(slot: 9, label: "Old")], resultCount: "")
        pages.show(catalog, page: 3)
        pages.renameFolder(FavoriteFolder(slot: 9, label: "New"))
        XCTAssertEqual(pages.catalog?.folders.first?.label, "New")
        XCTAssertEqual(pages.catalog?.galleries.first?.key, gallery.key)
        XCTAssertEqual(pages.known[3], url)
        XCTAssertEqual(pages.page(at: 0), 3)
    }

    func testDesktopFolderOverflowKeepsSelection() {
        for width in [32, 135, 144, 279, 584, 1105, 1112, 1250] {
            for slot in 0..<10 {
                let layout = DesktopFolders(width: CGFloat(width), selected: slot)
                let count = layout.visible.count
                XCTAssertEqual((layout.visible + layout.overflow).sorted(), Array(0..<10))
                XCTAssertLessThanOrEqual(count * 112 + (layout.overflow.isEmpty ? -8 : 32), width)
                if count > 0 { XCTAssertTrue(layout.visible.contains(slot)) }
            }
        }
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

    @MainActor
    func testInspectorKeepsGridAtEndpointWidths() async throws {
        final class Probe: ObservableObject {
            @Published var inspecting = false
            var widths: [CGFloat] = []
        }
        struct Host: View {
            @ObservedObject var probe: Probe
            var body: some View {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 168, maximum: 224), spacing: 16)]) {
                        ForEach(0..<60) { n in
                            Text("Tile \(n)").frame(maxWidth: .infinity, minHeight: 110)
                        }
                    }
                    .padding(20)
                }
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.width
                } action: { width in
                    if width > 0 { probe.widths.append(width) }
                }
                .modifier(CatalogGridViewport(inspecting: probe.inspecting))
                .stableInspector(isPresented: $probe.inspecting) {
                    Text("Details").inspectorColumnWidth(min: 280, ideal: 338, max: 480)
                }
            }
        }
        let probe = Probe()
        let panel = NSPanel(
            contentRect: NSRect(x: -3000, y: 20, width: 1060, height: 640),
            styleMask: [.titled, .nonactivatingPanel, .closable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentViewController = NSHostingController(rootView: Host(probe: probe))
        panel.setContentSize(NSSize(width: 1060, height: 640))
        panel.orderBack(nil)
        defer { panel.close() }
        try await Task.sleep(for: .milliseconds(350))
        let full = try XCTUnwrap(probe.widths.last)
        probe.widths.removeAll()
        probe.inspecting = true
        try await Task.sleep(for: .milliseconds(650))
        let narrow = try XCTUnwrap(probe.widths.last)
        XCTAssertLessThan(narrow, full - 250)
        probe.inspecting = false
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(probe.widths.last, full)
        XCTAssertEqual(probe.widths, [narrow, full])
        probe.inspecting = true
        try await Task.sleep(for: .milliseconds(90))
        probe.inspecting = false
        try await Task.sleep(for: .milliseconds(750))
        XCTAssertEqual(probe.widths.last, full)
        panel.setContentSize(NSSize(width: 820, height: 640))
        try await Task.sleep(for: .milliseconds(320))
        XCTAssertEqual(try XCTUnwrap(probe.widths.last), full - 240, accuracy: 1)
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

    #if DEBUG
        @MainActor
        func testCatalogSwitchesWithoutScrolling() async throws {
            guard #available(macOS 26, *) else { throw XCTSkip("Requires toolbar ranking picker") }
            let suite = UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let model = MacModel(defaults: PreferencesStore(defaults: defaults))
            let requests =
                [CatalogRequest(site: .public), CatalogRequest(site: .public, channel: .popular)]
                + ToplistPeriod.all.map { CatalogRequest(site: .public, channel: .top, toplist: $0.code) }
            for (index, request) in requests.enumerated() {
                let galleries = (0..<16).map { row in
                    Gallery(
                        url: "https://e-hentai.org/g/\(1000 + 20 * index + row)/0123456789/",
                        title: "Fixture \(index) / \(row)")
                }
                let value = Catalog(
                    galleries: galleries, url: request.url(), first: nil, previous: nil,
                    next: nil, last: nil, folders: [], resultCount: "")
                await model.repository.rememberCatalog(
                    value, for: request.url(), session: model.session, expires: .distantFuture)
                XCTAssertNil(
                    model.repository.cachedCatalog(
                        url: request.url(), session: Session(member: "12", hash: "fixtureOnly")))
            }
            let panel = NSPanel(
                contentRect: NSRect(x: -3000, y: 20, width: 1140, height: 640),
                styleMask: [.titled, .nonactivatingPanel, .closable, .resizable, .fullSizeContentView],
                backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.toolbar = NSToolbar(identifier: "CatalogSwitchTest")
            var firstTile = ""
            var catalog = CatalogView(model: model)
            catalog.onTileAppear = { gallery in
                if gallery.title.hasSuffix(" / 0") { firstTile = gallery.title }
            }
            panel.contentViewController = NSHostingController(rootView: catalog.defaultAppStorage(defaults))
            panel.setContentSize(NSSize(width: 1140, height: 640))
            panel.orderBack(nil)
            panel.makeKey()
            defer { panel.close() }
            try await Task.sleep(for: .milliseconds(400))
            let content = try XCTUnwrap(panel.contentView)
            let root = try XCTUnwrap(content.superview)
            func descendants<T: NSView>(_ view: NSView, _ type: T.Type) -> [T] {
                if let value = view as? T { return [value] }
                return view.subviews.flatMap { descendants($0, type) }
            }
            let sidebar = try XCTUnwrap(descendants(content, NSTableView.self).first { $0.numberOfRows > 5 })
            func click(_ point: NSPoint) async throws {
                try await mouse(panel, .leftMouseDown, point.x, y: point.y)
                try await mouse(panel, .leftMouseUp, point.x, y: point.y)
            }
            for index in [0, 1, 2, 3, 4, 5, 2, 0, 1] {
                if index < 2 || panel.title != "排行榜" {
                    let row = sidebar.rect(ofRow: sidebar.numberOfRows - (index == 2 ? 1 : 4 - index))
                    try await click(sidebar.convert(NSPoint(x: row.midX, y: row.midY), to: nil))
                } else {
                    let control = try XCTUnwrap(
                        descendants(root, NSSegmentedControl.self).first {
                            $0.segmentCount == 4 && !$0.isHiddenOrHasHiddenAncestor
                        })
                    let rect = control.convert(control.bounds, to: nil)
                    try await click(NSPoint(x: rect.minX + rect.width * (CGFloat(index - 2) + 0.5) / 4, y: rect.midY))
                }
                let expected = "Fixture \(index) / 0"
                for _ in 0..<20 where firstTile != expected { try await Task.sleep(for: .milliseconds(25)) }
                XCTAssertEqual(firstTile, expected, "Expected \(requests[index].url()) without scrolling")
            }
        }

    #endif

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
    func testSavedSearchPanelAndAccountColorsInNativeControls() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let query = SavedSearch("language:chinese", 2)
        let key = "catalog.savedSearches.v1"
        let group = TagGroup(
            namespace: "language", tags: ["japanese", "english"],
            translations: ["japanese": "日语", "english": "英语"],
            colors: ["japanese": 0x7f0000, "english": 0xffee88])
        let labels = InspectorTags(groups: [group]) { _ in }
        let panel = try await hostControl(labels)
        defer { panel.close() }
        let host = try XCTUnwrap(panel.contentView)
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        var red = 0
        var yellow = 0
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: 3) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 3) {
                guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.alphaComponent > 0.8 else {
                    continue
                }
                if c.redComponent - max(c.greenComponent, c.blueComponent) > 0.23 { red += 1 }
                if c.redComponent > 0.9 && c.greenComponent > 0.8 && c.blueComponent < 0.7 { yellow += 1 }
            }
        }
        XCTAssertGreaterThan(red, 10)
        XCTAssertGreaterThan(yellow, 10)

        var result: SavedSearch?
        let content = NSHostingView(
            rootView: SavedSearchPanel(current: query) { result = $0 }
                .defaultAppStorage(defaults).frame(width: 350, height: 180, alignment: .top))
        panel.setContentSize(NSSize(width: 350, height: 180))
        panel.contentView = content
        try await Task.sleep(for: .milliseconds(180))
        try await mouse(panel, .leftMouseDown, 283, y: 153)
        try await mouse(panel, .leftMouseUp, 283, y: 153)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(SavedSearch.read(defaults.data(forKey: key) ?? Data()), [query])
        try await mouse(panel, .leftMouseDown, 65, y: 103)
        try await mouse(panel, .leftMouseUp, 65, y: 103)
        XCTAssertEqual(result, query)
    }

    func testCatalogColorsFollowOriginalTagsThroughPagingAndRanking() throws {
        let url = try XCTUnwrap(URL(string: "https://e-hentai.org/toplist.php"))
        let html = """
            <table class="itg"><tr><td><a href="/g/1234/aa001122bb/"><div class="glink">Example</div></a>
            <div class="gt" title="language:chinese" style="background:radial-gradient(#555,#37f)"></div>
            <div class="gtw" title="artist:Some_Name" style="background-color:#abc"></div>
            <div class="gtl" title="language:japanese" style="background:#def"></div>
            <div class="gt" title="language:english" style="background:#eee"></div>
            <div class="gt" title="language:korean" style="background:#333"></div>
            <div class="gt" title="language:french" style="color:#aaa;border-color:#999"></div>
            </td></tr></table>
            """
        let parsed = try HTMLParser.catalog(base: url, html: html)
        let restored = try JSONDecoder().decode(Catalog.self, from: JSONEncoder().encode(parsed))
        var pages = CatalogPages()
        XCTAssertNil(pages.catalog)
        XCTAssertNil(pages.next)
        XCTAssertTrue(pages.known.isEmpty)
        pages.show(restored, page: 1)
        for i in 0..<100 {
            let site: Site = i.isMultiple(of: 2) ? .private : .public
            pages.rerouteRanking(to: site)
            XCTAssertEqual(pages.catalog?.galleries.first?.highlights?.first, 0x3377ff)
            XCTAssertTrue(pages.catalog?.galleries.first?.key.hasPrefix(site.host + "_") == true)
            XCTAssertEqual(pages.known[1], url)
        }
        pages = CatalogPages()
        pages.show(
            Catalog(
                galleries: [gallery(11)], url: base, first: nil, previous: nil, next: url, last: nil,
                folders: [], resultCount: ""), page: 1, site: .private)
        XCTAssertTrue(pages.append(restored))
        let catalog = try XCTUnwrap(pages.catalog)
        let book = try XCTUnwrap(catalog.galleries.last)
        XCTAssertTrue(book.url.contains(Site.private.host))
        XCTAssertEqual(book.highlights, [0x3377ff, 0xaabbcc, 0xddeeff, 0xeeeeee])
        XCTAssertNil(catalog.galleries.first?.catalogTags)
        let colors = book.catalogTags
        XCTAssertEqual(colors?.map(\.label).prefix(2), ["汉语", "Some_Name"])
        XCTAssertEqual(colors?.compactMap(\.color).count, 5)
        XCTAssertEqual(colors?.last?.label, "法语")
        let group = TagGroup(
            namespace: "language", tags: ["chinese", "japanese", "korean", "french"],
            translations: ["chinese": "中文"], colors: ["japanese": 0x111111])
        let filled = group.fillingMissingColors(from: colors)
        XCTAssertEqual(filled.colors, ["chinese": 0x3377ff, "japanese": 0x111111, "korean": 0x333333])
        XCTAssertEqual(filled.query(for: "chinese"), #"language:"chinese$""#)
        XCTAssertEqual(group.fillingMissingColors(from: nil), group)
        let artist = TagGroup(namespace: "artist", tags: ["some name"])
        XCTAssertEqual(artist.fillingMissingColors(from: colors).colors["some name"], 0xaabbcc)
        let character = TagGroup(namespace: "character", tags: artist.tags)
        XCTAssertTrue(character.fillingMissingColors(from: colors).colors.isEmpty)
        XCTAssertTrue(pages.remove(book, from: nil, newSlot: nil))
        XCTAssertEqual(pages.catalog?.galleries.count, 1)
    }

    @MainActor
    func testGallerySelectsBeforeDoubleClickTimeout() async throws {
        var selections = 0
        var reads = 0
        let panel = try await hostControl(
            Color.gray.frame(width: 200, height: 44)
                .galleryActivation(select: { selections += 1 }, read: { reads += 1 }))
        defer { panel.close() }
        try await mouse(panel, .leftMouseDown, 140)
        try await mouse(panel, .leftMouseUp, 140)
        XCTAssertEqual(selections, 1)
        XCTAssertEqual(reads, 0)
    }

    func testHistoryRestoresTagColorsWithoutChangingSavedProgress() throws {
        let html = """
            <input id="tagset_enable" checked="checked">
            <div id="usertag_1"><div id="tagpreview_1" title="language:japanese"
                style="background:radial-gradient(#A58BE6,#856bc6)"></div>
                <input id="tagcolor_1" value="#A58BE6"></div>
            """
        let palette = try AccountTagPalette.parse(html)
        XCTAssertEqual(palette, ["language:japanese": 0xa58be6])
        XCTAssertTrue(try AccountTagPalette.parse(html.replacingOccurrences(of: "checked", with: "disabled")).isEmpty)
        let original = gallery(123)
        let projected = original.libraryDisplay(palette)
        XCTAssertEqual(projected.highlights, [0xa58be6])
        XCTAssertNil(projected.libraryDisplay([:]).highlights)
        let record = LibraryEntry(gallery: projected, page: 14, timestamp: 40, favorite: true)
        let saved = try JSONDecoder().decode(LibraryEntry.self, from: JSONEncoder().encode(record))
        XCTAssertEqual(saved.gallery.catalogTags?.first?.key, "language:japanese")
        XCTAssertEqual(saved.page, 14)
        XCTAssertTrue(saved.favorite)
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

    private let base = CatalogRequest(site: .private, channel: .cloud, folder: 2, sortByPosted: true).url()

    private func url(_ page: Int) -> URL {
        page == 1 ? base : base.settingQueryItem(name: "next", value: "\(page)")
    }

    private func gallery(_ id: Int) -> Gallery {
        Gallery(
            url: "https://exhentai.org/g/\(id)/123456789a/", title: "Book \(id)", category: "Manga",
            language: "Japanese")
    }

    private func page(_ index: Int, ids: [Int], next: Int?) -> Catalog {
        Catalog(
            galleries: ids.map(gallery), url: url(index), first: nil, previous: index == 1 ? nil : url(index - 1),
            next: next.map(url), last: nil, folders: [FavoriteFolder(slot: 2, label: "样例")], resultCount: "")
    }

    func testCatalogRequiresLoginOnlyForAccountChannelsAndPrivateSites() {
        for channel in Channel.allCases {
            let personal = channel == .cloud || channel == .watched
            XCTAssertEqual(channel.requiresAccount, personal)
            XCTAssertEqual(CatalogRequest(site: .public, channel: channel).requiresAccount, personal)
            XCTAssertTrue(CatalogRequest(site: .private, channel: channel).requiresAccount)
        }
    }

    func testCatalogDistinguishesPrivateFailureFromExpiredLogin() {
        let expired = CatError.loginRequired
        let privateOnly = CatalogFailure(expired, site: .private, publicVerified: true)
        XCTAssertEqual(privateOnly.issue, .privateDenied)
        XCTAssertFalse(privateOnly.message.contains("重新登录"))
        XCTAssertEqual(CatalogFailure(expired, site: .public, publicVerified: true).issue, .loginRequired)
        XCTAssertEqual(CatalogFailure(expired, site: .private, publicVerified: false).issue, .loginRequired)
        XCTAssertEqual(CatalogFailure(URLError(.timedOut), site: .private, publicVerified: true).issue, .network)
        XCTAssertEqual(CatalogFailure(CatError.challenge, site: .public, publicVerified: true).issue, .challenge)
        XCTAssertEqual(CatalogFailure(CatError.quota, site: .private, publicVerified: true).issue, .quota)
    }

    @MainActor
    func testGuestAccountRowOpensLoginExceptForSettingsButton() async throws {
        var logins = 0
        var settings = 0
        let row = AccountButton(connected: false, settings: { settings += 1 }, action: { logins += 1 })
        let host = NSHostingView(rootView: row.frame(width: 168, height: 44))
        let window = NSPanel(
            contentRect: NSRect(x: -3000, y: 0, width: 168, height: 44),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderBack(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(180))
        for (index, x) in [16, 48, 114, 150].enumerated() {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(
                    NSEvent.mouseEvent(
                        with: type, location: NSPoint(x: CGFloat(x), y: 22), modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, eventNumber: index, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
                NSApp.postEvent(event, atStart: false)
            }
            try await Task.sleep(for: .milliseconds(120))
            XCTAssertEqual(logins, min(index + 1, 3))
            XCTAssertEqual(settings, index == 3 ? 1 : 0)
        }
    }

    func testPrivateCloudKeepsFolderAndSortAcrossNavigation() throws {
        let html = """
            <div class="fp" onclick="location.href='favorites.php?favcat=2'"><div>7</div><div>样例</div></div>
            <table class="itg"><tr><td><a href="/g/1/123456789a/">Example</a></td></tr></table>
            <a id="dnext" href="/favorites.php?favcat=2&amp;next=1234">Next</a>
            """
        let first = try HTMLParser.catalog(base: base, html: html)
        XCTAssertEqual(first.folders, [FavoriteFolder(slot: 2, label: "样例")])
        let cursor = try XCTUnwrap(first.next)
        XCTAssertEqual(cursor.host, Site.private.host)
        XCTAssertEqual(cursor.queryValue(for: "favcat"), "2")
        XCTAssertEqual(cursor.queryValue(for: "inline_set"), "fs_p")
        XCTAssertEqual(cursor.queryValue(for: "next"), "1234")
    }

    func testContinuousCatalogRejectsStaleResponsesAndLoops() {
        var state = CatalogPages()
        state.show(page(1, ids: [1, 2], next: 2), page: 1)
        XCTAssertFalse(state.append(page(3, ids: [4], next: 4)))
        XCTAssertTrue(state.append(page(2, ids: [2, 3], next: 3)))
        XCTAssertTrue(state.append(page(3, ids: [4], next: 4)))
        XCTAssertTrue(state.append(page(4, ids: [5], next: 2)))
        XCTAssertNil(state.next)
        XCTAssertEqual(state.catalog?.galleries.map(\.gid), ["1", "2", "3", "4", "5"])
        XCTAssertEqual(state.page(at: 2), 2)
        XCTAssertEqual(state.page(at: 4), 4)
        XCTAssertEqual(state.known[3], url(3))
    }

    func testAppendIndexTracksRemovalReloadAndDuplicateOnlyPages() {
        var state = CatalogPages()
        state.show(page(1, ids: [1, 2], next: 2), page: 1)
        XCTAssertTrue(state.append(page(2, ids: [2, 1], next: 3)))
        XCTAssertEqual(state.boundaries.count, 1)
        XCTAssertTrue(state.remove(gallery(1), from: 2, newSlot: nil))
        XCTAssertTrue(state.append(page(3, ids: [1, 1, 2, 3], next: 4)))
        XCTAssertEqual(state.catalog?.galleries.map(\.gid), ["2", "1", "3"])
        XCTAssertEqual(state.page(at: 1), 3)
        state.show(page(1, ids: [3], next: 2), page: 1)
        XCTAssertTrue(state.append(page(2, ids: [3, 1], next: nil)))
        XCTAssertEqual(state.catalog?.galleries.map(\.gid), ["3", "1"])
    }

    func testPagerKeepsVisitedRangeAfterReturningToFirstPage() {
        var state = CatalogPages()
        let first = page(1, ids: [1], next: 2)
        state.show(first, page: 1)
        XCTAssertEqual(state.scrubLimit, 2)
        for number in 2...5 {
            XCTAssertTrue(state.append(page(number, ids: [number], next: number + 1)))
        }
        XCTAssertEqual(state.scrubLimit, 6)
        state.show(first, page: 1)
        XCTAssertEqual(state.scrubLimit, 5)
    }

    func testMovingFavoriteAdjustsIndicesAndKeepsOtherLoadedPages() {
        var state = CatalogPages()
        state.show(page(1, ids: [1, 2], next: 2), page: 1)
        state.append(page(2, ids: [3], next: 3))
        XCTAssertFalse(state.remove(gallery(1), from: nil, newSlot: 3))
        XCTAssertFalse(state.remove(gallery(1), from: 2, newSlot: 2))
        XCTAssertTrue(state.remove(gallery(1), from: 2, newSlot: 7))
        XCTAssertEqual(state.page(at: 1), 2)
        XCTAssertTrue(state.remove(gallery(3), from: 2, newSlot: nil))
        XCTAssertEqual(state.next, url(3))
        XCTAssertTrue(state.append(page(3, ids: [4], next: nil)))
        XCTAssertEqual(state.page(at: 1), 3)
        XCTAssertEqual(state.catalog?.galleries.map(\.gid), ["2", "4"])
    }

    func testJumpResolvesOnlyMissingCursorsAndBoundsWork() async throws {
        var state = CatalogPages()
        state.show(page(4, ids: [9], next: 5), page: 4)
        var calls: [URL] = []
        let path = try await state.resolve(target: 6, base: base) { cursor in
            calls.append(cursor)
            let index = try XCTUnwrap(Int(cursor.queryValue(for: "next") ?? ""))
            return self.page(index, ids: [index], next: index + 1)
        }
        XCTAssertEqual(calls, [url(4), url(5), url(6)])
        XCTAssertEqual(path.0.url, url(6))
        XCTAssertEqual(path.1[5], url(5))
        do {
            _ = try await state.resolve(target: 30, base: base) { _ in
                XCTFail("Must reject a distant jump before issuing requests")
                return self.page(1, ids: [], next: nil)
            }
            XCTFail("Jump unexpectedly accepted")
        } catch {
            XCTAssertTrue(error.userMessage.contains("太远"))
        }
    }

    func testLocalSearchAndResetPreserveTextQuery() {
        let item = gallery(4)
        XCTAssertTrue(item.matchesLibrarySearch(" book "))
        XCTAssertTrue(item.matchesLibrarySearch("漫画"))
        XCTAssertTrue(item.matchesLibrarySearch("日语"))
        XCTAssertFalse(item.matchesLibrarySearch("English"))
        var request = CatalogRequest(site: .private, channel: .watched, query: "tag language:chinese", exclude: 2)
        XCTAssertTrue(request.hasFilters)
        request.resetFilters()
        XCTAssertEqual(request, CatalogRequest(site: .private, channel: .watched, query: "tag"))
    }

    func testPrivateRankingRemapsOnlyContentAndPreservesPublicCursors() throws {
        let base = CatalogRequest(site: .private, channel: .top).url()
        let next = base.settingQueryItem(name: "p", value: "1")
        func ranking(_ url: URL, ids: [Int], next: URL?) -> Catalog {
            Catalog(
                galleries: ids.map { self.gallery($0).forRanking(on: .public) },
                url: url, first: nil, previous: nil, next: next, last: nil, folders: [], resultCount: "3")
        }
        let first = ranking(base, ids: [1, 2], next: next)
        var state = CatalogPages()
        state.show(first, page: 1, site: .private)
        XCTAssertEqual(state.next?.host, Site.public.host)
        XCTAssertEqual(state.catalog?.galleries.first?.key, gallery(1).key)
        XCTAssertTrue(state.append(ranking(next, ids: [2, 3], next: nil)))
        XCTAssertEqual(state.catalog?.galleries.map(\.key), [1, 2, 3].map { self.gallery($0).key })
        state.show(first, page: 1, site: .public)
        XCTAssertEqual(state.catalog?.galleries, first.galleries)
    }

    @MainActor
    func testDownloadRowOpensFromIconTextAndEmptySpace() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = MacModel()
        let host = NSHostingView(rootView: CatalogView(model: model).defaultAppStorage(defaults))
        let window = NSPanel(
            contentRect: NSRect(x: -3000, y: 0, width: 1100, height: 600),
            styleMask: [.titled, .nonactivatingPanel, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderBack(nil)
        window.makeKey()
        defer { window.close() }
        func tables(_ view: NSView) -> [NSTableView] {
            if let table = view as? NSTableView { return [table] }
            return view.subviews.flatMap { tables($0) }
        }
        try await Task.sleep(for: .milliseconds(350))
        let sidebar = try XCTUnwrap(tables(host).first(where: { $0.numberOfRows > 5 }))
        // A selection change alone used to leave the old content visible. Assert
        // both the window title and the presence of the destination's own list.
        let clicks = [
            (3, 0.4, "本地收藏"), (5, 0.15, "下载"), (1, 0.5, "阅读历史"),
            (5, 0.30, "下载"), (2, 0.50, "最近打开"), (5, 0.85, "下载"),
        ]
        for (row, fraction, title) in clicks {
            let rect = sidebar.rect(ofRow: row)
            let point = sidebar.convert(NSPoint(x: rect.minX + fraction * rect.width, y: rect.midY), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(
                    NSEvent.mouseEvent(
                        with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber, context: nil, eventNumber: row, clickCount: 1,
                        pressure: type == .leftMouseDown ? 1 : 0))
                NSApp.postEvent(event, atStart: false)
            }
            try await Task.sleep(for: .milliseconds(220))
            XCTAssertEqual(sidebar.selectedRow, row)
            XCTAssertEqual(window.title, title)
            if title == "下载" { XCTAssertTrue(tables(host).contains { $0 !== sidebar }) }
        }
    }

}

extension CatalogParityTests {
    @MainActor
    private func hostControl(_ view: some View) async throws -> NSPanel {
        let window = NSPanel(
            contentRect: NSRect(x: -2900, y: 10, width: 280, height: 56),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view.frame(width: 280, height: 56))
        window.orderBack(nil)
        try await Task.sleep(for: .milliseconds(180))
        return window
    }

    @MainActor
    private func mouse(_ panel: NSPanel, _ type: NSEvent.EventType, _ x: CGFloat, y: CGFloat = 28) async throws {
        let event = try XCTUnwrap(
            NSEvent.mouseEvent(
                with: type, location: NSPoint(x: x, y: y),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 10, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
        NSApp.postEvent(event, atStart: false)
        try await Task.sleep(for: .milliseconds(65))
    }

    @MainActor
    func testCatalogWindowUsesNativeNavigationControls() async throws {
        guard #available(macOS 26, *) else { throw XCTSkip("Requires the Liquid Glass toolbar") }
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let original = NSApp.appearance
        defer {
            defaults.removePersistentDomain(forName: suite)
            NSApp.appearance = original
        }
        let model = MacModel(defaults: PreferencesStore(defaults: defaults))
        let panel = NSPanel(
            contentRect: NSRect(x: -3000, y: 50, width: 1020, height: 600),
            styleMask: [.nonactivatingPanel, .titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.toolbar = NSToolbar(identifier: "CatalogTest")
        panel.contentViewController = NSHostingController(
            rootView: CatalogView(model: model).defaultAppStorage(defaults))
        panel.setContentSize(NSSize(width: 1020, height: 600))
        panel.orderBack(nil)
        defer { panel.close() }
        try await Task.sleep(for: .milliseconds(380))

        func descendants<T: NSView>(_ view: NSView, of type: T.Type) -> [T] {
            if let match = view as? T { return [match] }
            return view.subviews.flatMap { descendants($0, of: type) }
        }
        let content = try XCTUnwrap(panel.contentView)
        let root = try XCTUnwrap(content.superview)
        func navigationControl(_ labels: [String], selected: Int) throws -> CGRect {
            let control = try XCTUnwrap(
                descendants(root, of: NSSegmentedControl.self).first { segment in
                    (0..<segment.segmentCount).map { segment.label(forSegment: $0) } == labels
                        && !segment.isHiddenOrHasHiddenAncestor
                })
            let rect = control.convert(control.bounds, to: nil)
            if rect.minY < panel.contentLayoutRect.maxY {
                XCTAssertEqual(labels, Site.allCases.map(\.label))
                #if compiler(>=6.4)
                    if #available(macOS 27, *) { XCTAssertEqual(control.role, .tabs) }
                #endif
            }
            XCTAssertEqual(control.selectedSegment, selected)
            XCTAssertEqual(control.trackingMode, .selectOne)
            return rect
        }
        let sites = try navigationControl(Site.allCases.map(\.label), selected: 0)
        func drag(_ rect: CGRect, from start: CGFloat, to end: CGFloat) async throws {
            try await mouse(panel, .leftMouseDown, rect.minX + rect.width * start, y: rect.midY)
            for step in 1...8 {
                let position = start + (end - start) * CGFloat(step) / 8
                try await mouse(panel, .leftMouseDragged, rect.minX + rect.width * position, y: rect.midY)
            }
            try await mouse(panel, .leftMouseUp, rect.minX + rect.width * end, y: rect.midY)
        }
        // Signed out on the private site, ranking changes stay offline.
        try await drag(sites, from: 0.25, to: 0.75)
        guard model.preferences.site == .private else { return XCTFail("Site drag did not commit") }
        let sidebar = try XCTUnwrap(descendants(content, of: NSTableView.self).first { $0.numberOfRows > 5 })
        let row = sidebar.rect(ofRow: sidebar.numberOfRows - 1)
        let point = sidebar.convert(NSPoint(x: row.midX, y: row.midY), to: nil)
        try await mouse(panel, .leftMouseDown, point.x, y: point.y)
        try await mouse(panel, .leftMouseUp, point.x, y: point.y)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(panel.title, "排行榜")
        let periods = ToplistPeriod.all.map(\.label)
        let ranking = try navigationControl(periods, selected: 0)
        try await drag(ranking, from: 0.125, to: 0.875)
        #if compiler(>=6.4)
            if #available(macOS 27, *) {
                panel.setContentSize(NSSize(width: 740, height: 480))
                try await Task.sleep(for: .milliseconds(300))
            }
        #endif
        _ = try navigationControl(periods, selected: 3)
        _ = try navigationControl(Site.allCases.map(\.label), selected: 1)
    }

    @MainActor
    func testCatalogSegmentsSupportDragScrubCancelAndClick() async throws {
        var writes = [String]()
        let choices = ToplistPeriod.all
        let segment = CatalogSegments(
            title: "榜单周期", values: choices.map(\.code),
            selection: Binding(get: { writes.last ?? choices[0].code }, set: { writes.append($0) }),
            label: { code in choices.first { $0.code == code }?.label ?? code }
        )
        let panel = try await hostControl(segment.pickerStyle(.segmented).controlSize(.large).frame(width: 260))
        defer { panel.close() }
        // Press and drag across segments; only commits once on release.
        try await mouse(panel, .leftMouseDown, 44)
        for x: CGFloat in [106, 170, 234] { try await mouse(panel, .leftMouseDragged, x) }
        XCTAssertTrue(writes.isEmpty)
        try await mouse(panel, .leftMouseUp, 234)
        XCTAssertEqual(writes, [choices[3].code])
        // Dragging vertically away cancels selection change.
        try await mouse(panel, .leftMouseDown, 234)
        try await mouse(panel, .leftMouseDragged, 48, y: 110)
        try await mouse(panel, .leftMouseUp, 48, y: 110)
        XCTAssertEqual(writes.count, 1)
        // Direct click switches immediately.
        try await mouse(panel, .leftMouseDown, 108)
        try await mouse(panel, .leftMouseUp, 108)
        XCTAssertEqual(writes.last, choices[1].code)
    }

    @MainActor
    func testCatalogSiteSwitchTracksDragInBothDirections() async throws {
        var writes = [Site]()
        let sites = CatalogSegments(
            title: "站点", values: Site.allCases,
            selection: Binding(get: { writes.last ?? .public }, set: { writes.append($0) }),
            label: \.label
        )
        let panel = try await hostControl(sites.pickerStyle(.segmented).controlSize(.large).frame(width: 156))
        defer { panel.close() }
        for (a, b) in [(100, 180), (180, 100)] {
            try await mouse(panel, .leftMouseDown, CGFloat(a))
            try await mouse(panel, .leftMouseDragged, CGFloat(b))
            try await mouse(panel, .leftMouseUp, CGFloat(b))
        }
        XCTAssertEqual(writes, [.private, .public])
    }

    @MainActor
    func testFloatingCatalogPagerSupportsOneClickHomeAndPagedNavigation() async throws {
        var homeClicks = 0
        var lastClicks = 0
        var moves = [Int]()
        var contWidth: CGFloat = 0
        let continuous = FloatingCatalogPager(
            page: 4, count: 100, continuousScroll: true, online: true, busy: false,
            hasPrevious: true, hasNext: true, hasLast: true, showReturnHome: true,
            maximumJumpPage: nil, onMove: { moves.append($0) }, onGoHome: { homeClicks += 1 },
            onGoLast: {}, onJump: { _ in }, onLoadNext: {}, onToggleContinuous: { _ in }
        )
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }, action: { contWidth = $0 })
        let contPanel = try await hostControl(continuous)
        defer { contPanel.close() }
        XCTAssertGreaterThan(contWidth, 90)
        // Click the trailing one-click home/top icon button inside the centered continuous capsule.
        let homeX = 140 + contWidth / 2 - 19
        try await mouse(contPanel, .leftMouseDown, homeX, y: 28)
        try await mouse(contPanel, .leftMouseUp, homeX, y: 28)
        XCTAssertEqual(homeClicks, 1)

        var classicWidth: CGFloat = 0
        let classic = FloatingCatalogPager(
            page: 3, count: 50, continuousScroll: false, online: true, busy: false,
            hasPrevious: true, hasNext: true, hasLast: true, showReturnHome: true,
            maximumJumpPage: nil, onMove: { moves.append($0) }, onGoHome: { homeClicks += 1 },
            onGoLast: { lastClicks += 1 }, onJump: { _ in }, onLoadNext: nil, onToggleContinuous: { _ in }
        )
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }, action: { classicWidth = $0 })
        let classicPanel = try await hostControl(classic)
        defer { classicPanel.close() }
        XCTAssertGreaterThan(classicWidth, 160)
        let leftEdge = 140 - classicWidth / 2
        let rightEdge = 140 + classicWidth / 2
        // Home and last flank the previous/next pair at equal distances from the center.
        for x in [leftEdge + 20, leftEdge + 52, rightEdge - 52, rightEdge - 20] {
            try await mouse(classicPanel, .leftMouseDown, x, y: 28)
            try await mouse(classicPanel, .leftMouseUp, x, y: 28)
        }
        XCTAssertEqual(moves, [-1, 1])
        XCTAssertEqual(homeClicks, 2)
        XCTAssertEqual(lastClicks, 1)
    }

    @MainActor
    func testNativeScrubSliderSnapsAndCommitsIncludingRTL() async throws {
        XCTAssertEqual(NativeScrubSlider.snapped(121.9, in: 120...246, step: 4), 120)
        XCTAssertEqual(NativeScrubSlider.snapped(122.1, in: 120...246, step: 4), 124)
        XCTAssertEqual(NativeScrubSlider.snapped(999, in: 120...246, step: 4), 246)
        for rtl in [false, true] {
            var preview: Double?
            var writes = [Double]()
            let control = NativeScrubSlider(
                title: "进度", range: 1...101, value: 51,
                preview: Binding(get: { preview }, set: { preview = $0 }), reversed: rtl, commit: { writes.append($0) })
            let panel = try await hostControl(control.frame(width: 176))
            defer { panel.close() }
            try await mouse(panel, .leftMouseDown, 140)
            try await mouse(panel, .leftMouseDragged, 224)
            try await mouse(panel, .leftMouseUp, 224)
            let committed = try XCTUnwrap(writes.last)
            if rtl {
                XCTAssertLessThan(committed, 25)
            } else {
                XCTAssertGreaterThan(committed, 75)
            }
            XCTAssertNil(preview)
        }
    }
}

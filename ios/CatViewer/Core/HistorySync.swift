import CryptoKit
import Security
import SwiftUI

// Shared with Android and Windows. Only original tag keys travel between accounts.
struct HistoryMetadata: Codable, Sendable, Equatable {
  var cover: String
  var category: String
  var language: String
  var rating: String
  var posted: String
  var uploader: String
  var tags: [String]

  static func safeCover(_ raw: String) -> String {
    guard raw.utf8.count <= 2048, let url = URL(string: raw), url.scheme == "https",
      let host = url.host?.lowercased(), url.user == nil, url.password == nil,
      url.port == nil || url.port == 443,
      host == "s.exhentai.org" || host == "ehgt.org" || host.hasSuffix(".ehgt.org")
    else { return "" }
    return raw
  }

  init?(_ gallery: Gallery) {
    cover = Self.safeCover(gallery.cover)
    category = gallery.category
    language = gallery.language
    rating = gallery.rating
    posted = gallery.posted
    uploader = gallery.historyUploader ?? ""
    tags = (gallery.catalogTags ?? []).prefix(256).map(\.key)
    guard !cover.isEmpty || !category.isEmpty || !tags.isEmpty else { return nil }
  }

  mutating func sanitize() {
    cover = Self.safeCover(cover)
    if rating.utf8.count > 16 || !(0...5).contains(Double(rating) ?? -1) { rating = "" }
    category = String(category.prefix(80))
    language = String(language.prefix(80))
    posted = String(posted.prefix(80))
    uploader = String(uploader.prefix(256))
    tags = tags.prefix(256).filter { $0.utf8.count <= 512 && $0.contains(":") }
  }

  mutating func fill(from other: Self) {
    if cover.isEmpty { cover = other.cover }
    if category.isEmpty { category = other.category }
    if language.isEmpty { language = other.language }
    if rating.isEmpty { rating = other.rating }
    if posted.isEmpty { posted = other.posted }
    if uploader.isEmpty { uploader = other.uploader }
    if tags.count < other.tags.count { tags = other.tags }
  }
}

struct HistoryRecord: Codable, Sendable, Equatable {
  let url: String
  let title: String
  var meta: HistoryMetadata?
  var pages: Int
  let page: Int
  let at: Int64
  // Page zero is reserved for deletions. A wildcard clears only reads at or before its timestamp.
  init(deleting url: String, at: Int64) {
    self.url = url
    self.at = at
    page = 0
    pages = 0
    title = ""
  }
  var valid: Bool {
    guard (1...32_503_680_000_000).contains(at) else { return false }
    if page == 0 {
      guard title.isEmpty, pages == 0 else { return false }
      if url == "*" { return true }
    }
    guard let link = galleryAddress(url), link.absoluteString == url, let host = link.host,
      ["e-hentai.org", "exhentai.org"].contains(host)
    else { return false }
    return title.utf8.count <= 4096 && (0...100000).contains(page) && (0...100000).contains(pages)
  }
  init(_ entry: LibraryEntry) {
    url = entry.gallery.url
    title = String(entry.gallery.title.prefix(600))
    meta = entry.page > 0 ? HistoryMetadata(entry.gallery) : nil
    pages = entry.gallery.pages
    page = entry.page
    at = Self.milliseconds(entry)
  }
  static func milliseconds(_ entry: LibraryEntry) -> Int64 {
    Int64((entry.timestamp * 1000).rounded())
  }
  func merging(_ old: Self?) -> Self {
    guard let old else { return self }
    let wins = newer(than: old)
    var best = wins ? self : old
    let fallback = wins ? old : self
    guard best.page > 0 && fallback.page > 0 else { return best }
    if best.pages == 0 { best.pages = fallback.pages }
    if let more = fallback.meta {
      if best.meta == nil { best.meta = more } else { best.meta?.fill(from: more) }
    }
    return best
  }

  func gallery(filling old: Gallery?) -> Gallery {
    guard let m = meta else { return old ?? Gallery(url: url, title: title, pages: pages) }
    let known = old?.url == url ? old : nil
    // Reuse complete local metadata without reparsing the URL or rebuilding tags.
    if let g = known, !g.title.isEmpty || title.isEmpty, g.pages > 0 || pages == 0,
      !g.cover.isEmpty || m.cover.isEmpty, !g.category.isEmpty || m.category.isEmpty,
      !g.language.isEmpty || m.language.isEmpty, !g.rating.isEmpty || m.rating.isEmpty,
      !g.posted.isEmpty || m.posted.isEmpty,
      g.historyUploader?.isEmpty == false || m.uploader.isEmpty,
      (g.catalogTags?.count ?? 0) >= m.tags.count
    {
      return g
    }
    func field(_ local: String?, _ remote: String) -> String {
      if let local, !local.isEmpty { return local }
      return remote
    }
    var result = Gallery(
      url: url, title: field(known?.title, title),
      cover: field(known?.cover, m.cover), category: field(known?.category, m.category),
      pages: (known?.pages ?? 0) > 0 ? known?.pages ?? pages : pages,
      language: field(known?.language, m.language), rating: field(known?.rating, m.rating),
      posted: field(known?.posted, m.posted))
    result.historyUploader =
      m.uploader.isEmpty ? known?.historyUploader : field(known?.historyUploader, m.uploader)
    result.catalogTags = known?.catalogTags
    result.highlights = known?.highlights
    if m.tags.count > (result.catalogTags?.count ?? 0) {
      result.catalogTags = m.tags.compactMap { CatalogTag($0, color: nil) }
    }
    return result
  }

  func newer(than other: Self?) -> Bool {
    guard let other else { return true }
    return newer(at: other.at, page: other.page)
  }

  func newer(at timestamp: Int64, page previous: Int) -> Bool {
    (at, page == 0 ? Int.max : page) > (timestamp, previous == 0 ? Int.max : previous)
  }
}

struct HistoryProfile: Codable, Sendable, Equatable {
  var address = ""
  var user = ""
  var token = ""
  var device = UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
  var auto = true

  private static func query(_ account: String) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "org.ehviewer.history-sync.v1",
      kSecAttrAccount as String: account,
    ]
  }
  static func read(account: String = "default") throws -> Self? {
    if account == "default", NSClassFromString("XCTestCase") != nil { return nil }
    var q = query(account)
    q[kSecReturnData as String] = true
    var item: CFTypeRef?
    let code = SecItemCopyMatching(q as CFDictionary, &item)
    if code == errSecItemNotFound { return nil }
    guard code == errSecSuccess, let data = item as? Data else { throw CatError("请允许访问同步钥匙串") }
    return try restore(data)
  }

  // Never send credentials from a retired provider to a WebDAV server.
  static func restore(_ data: Data) throws -> Self {
    let profile = try JSONDecoder().decode(Self.self, from: data)
    if let fields = try JSONSerialization.jsonObject(with: data) as? [String: Any],
      fields["gist"] as? Bool == true
    {
      return HistoryProfile(auto: profile.auto)
    }
    return profile
  }
  static func save(_ profile: Self?, account: String = "default") throws {
    if account == "default", NSClassFromString("XCTestCase") != nil { throw CatError("测试请使用独立账号") }
    let q = query(account) as CFDictionary
    if let profile {
      let attrs = [kSecValueData as String: try JSONEncoder().encode(profile)]
      var code = SecItemUpdate(q, attrs as CFDictionary)
      if code == errSecItemNotFound {
        var entry = query(account)
        entry[kSecValueData as String] = attrs[kSecValueData as String]
        entry[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        code = SecItemAdd(entry as CFDictionary, nil)
      }
      guard code == errSecSuccess else { throw CatError("无法保存同步设置，请检查钥匙串权限") }
    } else {
      let code = SecItemDelete(q)
      guard code == errSecSuccess || code == errSecItemNotFound else { throw CatError("无法移除同步设置") }
    }
  }
}

private final class HistoryDelegate: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}

// Independent encrypted sidecars keep older history readers and clear-history compatible.
struct SyncedFolderOrder: Equatable, Sendable {
  let at: Int64
  let slots: [Int]

  static func account(_ member: String) -> String {
    sha256Hex("catviewer-folders-v1:" + member)
  }

  func newer(than other: Self?) -> Bool {
    guard let other else { return true }
    return at == other.at ? other.slots.lexicographicallyPrecedes(slots) : at > other.at
  }

  func data(_ account: String) -> Data {
    Data("\(account):\(at):\(slots.map(String.init).joined())".utf8)
  }

  static func parse(_ raw: Data, account: String) throws -> Self {
    let fields = String(decoding: raw, as: UTF8.self).split(
      separator: ":", omittingEmptySubsequences: false)
    guard fields.count == 3, fields[0] == account, let at = Int64(fields[1]),
      (1...32_503_680_000_000).contains(at), fields[2].utf8.sorted() == Array("0123456789".utf8)
    else { throw HistoryTransport.invalid }
    return Self(at: at, slots: fields[2].utf8.map { Int($0) - 48 })
  }
}

enum HistoryTransport {
  typealias Snapshot = [String: HistoryRecord]
  static let invalid = CatError("云端同步文件缺失或损坏，已停止同步")
  private static let prefix = "CV3."
  static func directoryKey(_ data: Data) throws -> SymmetricKey {
    guard let bytes = Data(base64Encoded: data), bytes.count == 32 else { throw invalid }
    return SymmetricKey(data: bytes)
  }
  static func encode(_ records: Snapshot, key: SymmetricKey) throws
    -> String
  {
    let data = try JSONEncoder().encode(Array(records.values))
    return try seal(data, key: key)
  }
  static func seal(_ data: Data, key: SymmetricKey) throws -> String {
    guard let combined = try AES.GCM.seal(data, using: key).combined, combined.count <= 5_999_997
    else {
      throw CatError("阅读记录过多，已停止同步以免截断")
    }
    let text = prefix + combined.base64EncodedString()
    guard text.utf8.count <= 8_000_000 else { throw CatError("阅读记录过多，已停止同步以免截断") }
    return text
  }
  static func decode(_ text: String, key: SymmetricKey) throws
    -> [HistoryRecord]
  {
    let raw = try open(text, key: key)
    guard var records = try? JSONDecoder().decode([HistoryRecord].self, from: raw) else {
      throw invalid
    }
    for i in records.indices {
      guard records[i].valid else { throw invalid }
      if records[i].page == 0 { records[i].meta = nil } else { records[i].meta?.sanitize() }
    }
    return records
  }
  static func open(_ text: String, key: SymmetricKey) throws -> Data {
    guard text.hasPrefix(prefix), text.utf8.count <= 8_000_000,
      let data = Data(base64Encoded: String(text.dropFirst(prefix.count))),
      let raw = try? AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key)
    else { throw invalid }
    return raw
  }
  static func endpoint(_ p: HistoryProfile) throws -> URL {
    guard var url = URL(string: p.address), url.scheme == "https", url.host != nil, url.user == nil,
      url.password == nil, url.query == nil, url.fragment == nil, !p.user.isEmpty,
      !p.user.contains(":")
    else {
      throw CatError("请填写 HTTPS 目录地址与账号")
    }
    if url.lastPathComponent.lowercased() != "catviewer" {
      url.appendPathComponent("CatViewer", isDirectory: true)
    }
    return url.appendingPathComponent("", isDirectory: true)
  }
  static func compact(_ records: Snapshot) -> Snapshot {
    guard let cleared = records["*"]?.at else { return records }
    return records.filter { $0.key == "*" || $0.value.at > cleared }
  }

  static func exchange(
    _ original: HistoryProfile, local: [String: LibraryEntry], deletions: [String: Int64],
    account: String?, order: SyncedFolderOrder?
  ) async throws -> (
    HistoryProfile, Snapshot, SyncedFolderOrder?, Bool
  ) {
    let p = original
    guard !p.token.isEmpty else { throw CatError("请填写 WebDAV 应用密码") }
    let url = try endpoint(p)
    let config = URLSessionConfiguration.ephemeral
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.urlCache = nil
    config.timeoutIntervalForResource = 35
    let session = URLSession(configuration: config, delegate: HistoryDelegate(), delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    let auth = "Basic " + Data("\(p.user):\(p.token)".utf8).base64EncodedString()
    func request(_ method: String, _ target: URL, body: Data? = nil, tag: String? = nil)
      async throws -> (Data, HTTPURLResponse)
    {
      var r = URLRequest(url: target)
      r.httpMethod = method
      r.setValue("CatViewer", forHTTPHeaderField: "User-Agent")
      r.setValue(auth, forHTTPHeaderField: "Authorization")
      if method == "PROPFIND" { r.setValue("1", forHTTPHeaderField: "Depth") }
      if let body {
        r.httpBody = body
        r.setValue("text/plain", forHTTPHeaderField: "Content-Type")
      }
      if method == "PUT" {
        r.setValue(tag ?? "*", forHTTPHeaderField: tag == nil ? "If-None-Match" : "If-Match")
      }
      let (data, res) = try await session.data(for: r)
      guard let http = res as? HTTPURLResponse, data.count <= 10_000_000 else { throw invalid }
      let code = http.statusCode
      guard
        (200..<300).contains(code) || (method == "PROPFIND" && [404, 409].contains(code))
          || (method == "MKCOL" && [403, 405, 409].contains(code))
      else {
        if code == 412 { throw CatError("另一台设备刚更新，请重新同步") }
        throw CatError("同步服务返回 \(code)，请检查地址和权限")
      }
      return (data, http)
    }
    var remote = Snapshot()
    guard p.device.range(of: "^[0-9a-f]{32}$", options: .regularExpression) != nil else {
      throw invalid
    }
    var tag: String?
    var (data, res) = try await request("PROPFIND", url)
    if [404, 409].contains(res.statusCode) {
      _ = try await request("MKCOL", url)
      (data, res) = try await request("PROPFIND", url)
    }
    guard res.statusCode == 207, let xml = String(data: data, encoding: .utf8),
      xml.contains("multistatus")
    else { throw invalid }
    let pattern = try NSRegularExpression(
      pattern: "(?:/|>)(cv3-[a-f0-9]{32}(?:[.]key|-[a-f0-9]{32}[.]txt))<")
    let names = Set(
      pattern.matches(in: xml, range: NSRange(xml.startIndex..., in: xml)).map {
        (xml as NSString).substring(with: $0.range(at: 1))
      })
    let files = names.filter { $0.hasSuffix(".txt") }.sorted()
    let keyFiles = names.filter { $0.hasSuffix(".key") }.sorted()
    guard files.count <= 64, keyFiles.count <= 64 else { throw invalid }
    // Concurrent first connections may each create a key. Keep writing to the existing device file.
    var keys: [String: SymmetricKey] = [:]
    for name in keyFiles {
      let (file, _) = try await request("GET", url.appendingPathComponent(name))
      keys[String(name.prefix(36))] = try directoryKey(file)
    }
    if names.isEmpty {
      let id = "cv3-" + UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
      let key = SymmetricKey(size: .bits256)
      let body = key.withUnsafeBytes { Data($0).base64EncodedData() }
      _ = try await request("PUT", url.appendingPathComponent(id + ".key"), body: body)
      keys[id] = key
    }
    let suffix = "-" + p.device + ".txt"
    let existingID = files.first(where: { $0.hasSuffix(suffix) }).map { String($0.prefix(36)) }
    guard let id = existingID ?? keys.keys.min(), let key = keys[id] else { throw invalid }
    let filename = id + suffix
    var own = Snapshot()
    for name in files {
      guard let fileKey = keys[String(name.prefix(36))] else { throw invalid }
      let (file, http) = try await request("GET", url.appendingPathComponent(name))
      if name == filename {
        tag = http.value(forHTTPHeaderField: "ETag")
        guard tag != nil else { throw invalid }
      }
      guard let text = String(data: file, encoding: .utf8) else { throw invalid }
      for record in try decode(text, key: fileKey) {
        if name == filename { own[record.url] = record }
        remote[record.url] = record.merging(remote[record.url])
      }
    }
    remote = compact(remote)
    var merged = remote
    for (url, at) in deletions {
      let r = HistoryRecord(deleting: url, at: at)
      guard r.valid else { throw invalid }
      if r.newer(than: merged[url]) { merged[url] = r }
    }
    for entry in local.values where entry.page > 0 {
      let r = HistoryRecord(entry)
      if r.valid { merged[r.url] = r.merging(merged[r.url]) }
    }
    merged = compact(merged)
    if merged != remote || files.isEmpty || (tag != nil && own != merged) {
      guard tag != nil || files.count < 64 else { throw invalid }
      let text = try encode(merged, key: key)
      _ = try await request(
        "PUT", url.appendingPathComponent(filename), body: Data(text.utf8), tag: tag)
    }
    // A failed order exchange must not block reading progress or clear pending edits.
    do {
      var latest: SyncedFolderOrder?
      if let account {
        let ending = ".\(account).order"
        let pattern = try NSRegularExpression(
          pattern: "(?:/|>)(cv3-[a-f0-9]{32}-[a-f0-9]{32}[.]\(account)[.]order)<")
        let files = Set(
          pattern.matches(in: xml, range: NSRange(xml.startIndex..., in: xml)).map {
            (xml as NSString).substring(with: $0.range(at: 1))
          })
        guard files.count <= 64 else { throw invalid }
        let ownName = "\(id)-\(p.device)" + ending
        var ownTag: String?
        for name in files.sorted() {
          guard let fileKey = keys[String(name.prefix(36))] else { throw invalid }
          let (body, response) = try await request("GET", url.appendingPathComponent(name))
          guard body.count <= 1024, let text = String(data: body, encoding: .utf8) else {
            throw invalid
          }
          if name == ownName { ownTag = response.value(forHTTPHeaderField: "ETag") }
          let value = try SyncedFolderOrder.parse(open(text, key: fileKey), account: account)
          if value.newer(than: latest) { latest = value }
        }
        if let order, order.newer(than: latest), latest == nil || order.at > 1 {
          guard files.contains(ownName) ? ownTag != nil : files.count < 64 else { throw invalid }
          let text = try seal(order.data(account), key: key)
          _ = try await request(
            "PUT", url.appendingPathComponent(ownName), body: Data(text.utf8), tag: ownTag)
          latest = order
        }
      }
      return (p, merged, latest, false)
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      try Task.checkCancellation()
      return (p, merged, nil, true)
    }
  }
}

@MainActor @Observable final class HistorySync {
  @ObservationIgnored var member: () -> String = { "" }
  var busy = false
  var message = "在其他设备上继续阅读"
  private var pending: Task<Void, Never>?
  private var pendingAfterRun = false
  private var firstTurn: TimeInterval?
  private var lastRun: TimeInterval?
  private var urgent = false

  #if os(macOS)
    private let credentials: MacWebDAVStore
    private var lastFinished: TimeInterval?
    convenience init() {
      self.init(defaults: .standard, credentials: MacWebDAVStore())
    }

    init(defaults: UserDefaults, credentials: MacWebDAVStore) {
      self.defaults = defaults
      self.credentials = credentials
    }

    // Keychain prompts and switching apps both produce activation events.
    // Only coalesce these passive checks, never a page turn, edit or deletion.
    func activated(
      _ store: LibraryStore, update: @escaping @MainActor ([String: LibraryEntry]) -> Void
    ) {
      guard !busy, pending == nil, loadingProfile == nil else { return }
      if let lastFinished, ProcessInfo.processInfo.systemUptime - lastFinished < 2 { return }
      schedule(store, update: update)
    }
  #else
    init() { defaults = .standard }
  #endif

  private let defaults: UserDefaults
  private var loadingProfile: Task<HistoryProfile?, Error>?

  func loadProfile(automatic: Bool) async throws -> HistoryProfile? {
    guard !testing else { return nil }
    if let loadingProfile { return try await loadingProfile.value }
    #if os(macOS)
      let credentials = self.credentials
      let task = Task.detached(priority: .utility) { try credentials.load(automatic: automatic) }
    #else
      let task = Task.detached(priority: .utility) { try HistoryProfile.read() }
    #endif
    loadingProfile = task
    defer { loadingProfile = nil }
    return try await task.value
  }

  private func saveProfile(_ value: HistoryProfile?) throws {
    guard !testing else { return }
    #if os(macOS)
      try credentials.save(value)
    #else
      try HistoryProfile.save(value)
    #endif
  }

  // A short pause sends the first edit. Bound both the request rate and continuous-turn delay.
  static func progressDelay(now: TimeInterval, first: TimeInterval, last: TimeInterval?) -> Int {
    let due = min(first + 20, max(now + 2, (last ?? (now - 12)) + 12))
    return max(0, Int(((due - now) * 1000).rounded()))
  }
  func progress(
    _ store: LibraryStore, update: @escaping @MainActor ([String: LibraryEntry]) -> Void
  ) {
    guard !urgent, defaults.bool(forKey: marker) else { return }
    let now = ProcessInfo.processInfo.systemUptime
    let first = firstTurn ?? now
    firstTurn = first
    schedule(
      store, delay: Self.progressDelay(now: now, first: first, last: lastRun), turning: true,
      update: update)
  }
  func flushTurns(
    _ store: LibraryStore, update: @escaping @MainActor ([String: LibraryEntry]) -> Void
  ) {
    if firstTurn != nil { schedule(store, delay: 0, update: update) }
  }
  // Legacy records have no artwork. Only resolve entries on the currently displayed history page.
  @ObservationIgnored private var attempts: [String: Date] = [:]
  func repair(
    _ candidates: [Gallery], store: LibraryStore, repository: GalleryRepository,
    session: Session, minutes: Int, update: @escaping @MainActor ([String: LibraryEntry]) -> Void
  ) async {
    for g in candidates where g.cover.isEmpty || g.category.isEmpty {
      if Task.isCancelled { return }
      if g.url.hasPrefix("https://exhentai.org/") && !session.privateReady { continue }
      if let last = attempts[g.url], Date().timeIntervalSince(last) < 180 { continue }
      try? await Task.sleep(for: .milliseconds(900))
      guard !Task.isCancelled else { return }
      let entries = await store.loadAsync()
      guard let item = entries[g.key], item.page > 0, item.gallery.url == g.url,
        item.gallery.cover.isEmpty || item.gallery.category.isEmpty
      else { continue }
      attempts[g.url] = Date()
      guard
        let detail = try? await repository.detail(
          gallery: g, session: session, metaMinutes: minutes),
        detail.gallery.url == g.url
      else { continue }
      if Task.isCancelled {
        attempts[g.url] = nil
        return
      }
      var enriched = item
      enriched.gallery = detail.gallery
      if let result = store.applyHistory([g.url: HistoryRecord(enriched)], before: entries) {
        update(result)
      }
    }
  }
  // Hosted tests share the app container. Never run live sync or touch its deletion journal.
  private var testing: Bool {
    defaults === UserDefaults.standard && NSClassFromString("XCTestCase") != nil
  }
  private let marker = "history-sync.auto"
  private let active = "history-sync.device"
  private let journal = "history-sync.deletions"
  private var deletions: [String: Int64] {
    get { defaults.dictionary(forKey: journal) as? [String: Int64] ?? [:] }
    set { defaults.set(newValue, forKey: journal) }
  }
  func deleted(_ url: String) {
    guard !testing, defaults.string(forKey: active) != nil else { return }
    let time = Int64((Date().timeIntervalSince1970 * 1000).rounded())
    if url == "*" { deletions = [url: time] } else { deletions[url] = time }
  }
  func schedule(
    _ store: LibraryStore, delay: Int = 300, turning: Bool = false,
    update: @escaping @MainActor ([String: LibraryEntry]) -> Void
  ) {
    guard !testing, defaults.bool(forKey: marker) else { return }
    pending?.cancel()
    urgent = !turning
    pending = Task {
      try? await Task.sleep(for: .milliseconds(delay))
      guard !Task.isCancelled else { return }
      pending = nil
      urgent = false
      if busy {
        pendingAfterRun = true
        return
      }
      do {
        _ = try await run(nil, store, update: update)
      } catch {
        message = "自动同步未完成，请检查同步设置"
      }
    }
  }
  func setAuto(_ saved: HistoryProfile) throws {
    try saveProfile(saved)
    defaults.set(saved.auto, forKey: marker)
    if !saved.auto { cancelScheduledSync() }
    message = saved.auto ? "已开启自动同步" : "已改为手动同步"
  }
  func disconnect() throws {
    try saveProfile(nil)
    defaults.removeObject(forKey: active)
    defaults.removeObject(forKey: journal)
    defaults.removeObject(forKey: marker)
    cancelScheduledSync()
    message = "已断开，云端记录保留"
  }
  private func cancelScheduledSync() {
    pending?.cancel()
    pending = nil
    firstTurn = nil
    urgent = false
    pendingAfterRun = false
  }
  func run(
    _ profile: HistoryProfile?, _ store: LibraryStore, previous: HistoryProfile? = nil,
    update: @escaping @MainActor ([String: LibraryEntry]) -> Void
  ) async throws -> HistoryProfile? {
    guard !busy else { throw CatError("正在同步") }
    busy = true
    if firstTurn != nil { lastRun = ProcessInfo.processInfo.systemUptime }
    firstTurn = nil
    defer {
      busy = false
      #if os(macOS)
        lastFinished = ProcessInfo.processInfo.systemUptime
      #endif
      if pendingAfterRun {
        pendingAfterRun = false
        schedule(store, update: update)
      }
    }
    let manual = profile != nil
    var draft: HistoryProfile
    if let profile {
      draft = profile
    } else {
      let device = defaults.string(forKey: active)
      let loaded: HistoryProfile?
      do {
        loaded = try await loadProfile(automatic: true)
      } catch {
        message = "请打开同步设置，恢复 WebDAV 连接"
        return nil
      }
      guard !Task.isCancelled, defaults.bool(forKey: marker),
        device == defaults.string(forKey: active)
      else { return nil }
      guard let loaded, loaded.auto, !loaded.address.isEmpty else {
        defaults.removeObject(forKey: marker)
        return nil
      }
      draft = loaded
    }
    if manual, let previous, !previous.address.isEmpty,
      previous.user != draft.user
        || (try? HistoryTransport.endpoint(previous)) != (try? HistoryTransport.endpoint(draft))
    {
      draft.device = HistoryProfile().device
    }
    let connection = draft
    let queued = deletions
    let changes = defaults.string(forKey: active) == connection.device ? queued : [:]
    let before = await store.loadAsync()
    let folders = CloudFolderOrder(member: member())
    let order = folders.synced
    let account = folders.member.isEmpty ? nil : SyncedFolderOrder.account(folders.member)
    let (connected, records, latestOrder, orderFailed) = try await Task.detached(priority: .utility)
    {
      try await HistoryTransport.exchange(
        connection, local: before, deletions: changes, account: account, order: order)
    }.value
    guard queued == deletions else {
      pendingAfterRun = true
      throw CatError("本机记录有更新，等待下次同步")
    }
    if manual {
      if previous != connected { try saveProfile(connected) }
      defaults.set(connected.auto, forKey: marker)
      defaults.set(connected.device, forKey: active)
    }
    if let latestOrder, member() == folders.member, folders.synced == order, latestOrder != order {
      folders.receive(latestOrder)
    }
    if let latest = store.applyHistory(records, before: before) { update(latest) }
    if !queued.isEmpty { deletions = [:] }
    message =
      orderFailed
      ? "阅读记录已同步，收藏夹排序待重试" : "上次同步 " + Date().formatted(date: .abbreviated, time: .shortened)
    return connected
  }
}

#if os(iOS)
  private struct SyncInput: View {
    let title: String
    @Binding var text: String
    let hint: String
    let secret: Bool
    @State private var revealed = false
    @FocusState private var focused: Bool
    @Environment(\.scenePhase) private var phase

    var body: some View {
      HStack(spacing: 4) {
        Group {
          if secret && !revealed {
            SecureField(title, text: $text, prompt: Text(hint))
          } else {
            TextField(title, text: $text, prompt: Text(hint))
              .keyboardType(.default)
          }
        }
        .focused($focused)
        .labelsHidden()
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .textContentType(nil)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { focused = true })
        if secret {
          Button {
            revealed.toggle()
            focused = true
          } label: {
            Image(systemName: revealed ? "eye.slash" : "eye")
              .frame(width: 44, height: 44).contentShape(Rectangle())
          }
          .buttonStyle(.borderless)
          .accessibilityLabel((revealed ? "隐藏" : "显示") + title)
          .accessibilityHint("显示后可使用第三方输入法")
        }
      }
      .onChange(of: phase) { _, next in
        if next == .background { revealed = false }
      }
    }
  }
#endif

struct HistorySyncForm: View {
  let sync: HistorySync
  let store: LibraryStore
  let update: @MainActor ([String: LibraryEntry]) -> Void
  @State private var saved: HistoryProfile?
  @State private var value = HistoryProfile()
  @State private var error: String?
  @State private var confirm = false
  @State private var loaded = false
  #if os(iOS)
    @Environment(\.dynamicTypeSize) private var dynamicType
    @ScaledMetric(relativeTo: .body) private var labelWidth: CGFloat = 86
  #endif

  @ViewBuilder
  private func input(
    _ title: String, _ binding: Binding<String>, hint: String = "请输入", secret: Bool = false
  ) -> some View {
    #if os(iOS)
      let stacked = dynamicType.isAccessibilitySize || dynamicType >= .xxLarge
      let layout =
        stacked
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
        : AnyLayout(HStackLayout(spacing: 12))
      layout {
        Text(title).frame(width: stacked ? nil : labelWidth, alignment: .leading)
        SyncInput(title: title, text: binding, hint: hint, secret: secret)
          .id(title)
      }
      .listRowInsets(EdgeInsets(top: 4, leading: 20, bottom: 4, trailing: 20))
      .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    #else
      if secret {
        SecureField(title, text: binding, prompt: Text(hint))
      } else {
        TextField(title, text: binding, prompt: Text(hint))
      }
    #endif
  }

  var body: some View {
    Form {
      Section {
        input("服务地址", $value.address, hint: "https://dav.jianguoyun.com/dav/")
        input("账号", $value.user)
        input("应用密码", $value.token, secret: true)
      } header: {
        Text("WebDAV").textCase(nil)
      } footer: {
        Text("自动创建 CatViewer 文件夹，密钥也保存在该目录。")
      }
      Section {
        Toggle(
          "自动同步",
          isOn: Binding(
            get: { value.auto },
            set: { enabled in
              if var profile = saved {
                profile.auto = enabled
                do {
                  try sync.setAuto(profile)
                  saved = profile
                  if enabled { sync.schedule(store, update: update) }
                } catch {
                  self.error = error.userMessage
                  return
                }
              }
              value.auto = enabled
            }))
      } footer: {
        Text("同步阅读历史和同一站点账号的收藏夹顺序。删除和清空历史也会同步。")
      }
      Section {
        if let error { Text(error).foregroundStyle(.red) }
        HStack {
          if sync.busy { ProgressView().controlSize(.small) }
          Text(sync.message).font(.caption).foregroundStyle(.secondary)
          Spacer()
          Button(saved != nil ? "立即同步" : "连接并同步") {
            error = nil
            var p = value
            p.user = p.user.trimmingCharacters(in: .whitespacesAndNewlines)
            p.address = p.address.trimmingCharacters(in: .whitespacesAndNewlines)
            Task {
              do {
                guard let result = try await sync.run(p, store, previous: saved, update: update)
                else { return }
                saved = result
                value = result
              } catch { self.error = error.userMessage }
            }
          }.buttonStyle(.borderedProminent).disabled(
            value.token.isEmpty || value.address.isEmpty || value.user.isEmpty)
        }
        if saved != nil { Button("断开同步", role: .destructive) { confirm = true } }
      }
    }
    .formStyle(.grouped)
    #if os(iOS)
      .scrollDismissesKeyboard(.interactively)
      .environment(\.defaultMinListRowHeight, 48)
      .frame(maxWidth: 760)
      .frame(maxWidth: .infinity)
      .background(Color(uiColor: .systemGroupedBackground))
      .navigationTitle("阅读记录同步")
      .navigationBarTitleDisplayMode(.inline)
    #else
      .frame(height: 480)
    #endif
    .disabled(sync.busy || !loaded)
    .task {
      guard !loaded else { return }
      defer { loaded = true }
      do {
        value = try await sync.loadProfile(automatic: false) ?? HistoryProfile()
        saved = value.address.isEmpty ? nil : value
      } catch { self.error = error.userMessage }
    }
    .confirmationDialog("断开本机同步？云端记录会保留。", isPresented: $confirm, titleVisibility: .visible) {
      Button("断开", role: .destructive) {
        do {
          try sync.disconnect()
          saved = nil
          value = HistoryProfile()
          error = nil
        } catch { self.error = error.userMessage }
      }
    }
  }
}

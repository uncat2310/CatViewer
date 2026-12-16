import Foundation

enum HTMLParser {
    private static let pageCountRx = try! NSRegularExpression(pattern: #"(?<![:\d])([\d,]+)\s+pages?\b"#, options: [.caseInsensitive])
    private static let exactPageCountRx = try! NSRegularExpression(pattern: #"^\s*([\d,]+)\s+pages?\s*$"#, options: [.caseInsensitive])
    private static let cssImageRx = try! NSRegularExpression(pattern: #"url\(\s*['"]?([^'")]+)['"]?\s*\)"#, options: [.caseInsensitive])
    private static let dimensionsRx = try! NSRegularExpression(pattern: #"(?:^|;)\s*(width|height)\s*:\s*([0-9]{1,6})px\b"#, options: [.caseInsensitive])
    // The gallery uses both "url(...) -200px 0 no-repeat" and "background-position: 0 -160px".
    private static let coordinatesRx = try! NSRegularExpression(
        pattern: #"(?:\)|background-position\s*:)\s*(?:no-repeat\s+)?(-?[0-9]{1,6}px|-?0)\s+(-?[0-9]{1,6}px|-?0)(?=[\s;/!]|$)"#,
        options: [.caseInsensitive]
    )
    private static let retryRx = try! NSRegularExpression(pattern: #"\bnl\(['"]([^'"]+)['"]\)"#)
    private static let showKeyRx = try! NSRegularExpression(pattern: #"\bshowkey\s*=\s*['"]([0-9a-zA-Z_-]+)['"]"#)
    private static let ratingPosRx = try! NSRegularExpression(pattern: #"(-?\d+)px\s+(-?\d+)px"#)
    private static let archivePathRx = try! NSRegularExpression(pattern: #"['"]([^'"]*archiver\.php\?[^'"]+)['"]"#)
    private static let quotaUsedLimitRx = try! NSRegularExpression(pattern: #"([\d,]+)\s*/\s*([\d,]+)"#)
    private static let quotaResetCostRx = try! NSRegularExpression(pattern: #"([\d,]+)\s*GP"#, options: [.caseInsensitive])
    private static let archiveSizeRx = try! NSRegularExpression(pattern: #"\b[KMGT]i?B\b"#, options: [.caseInsensitive])
    private static let archiveCostRx = try! NSRegularExpression(pattern: #"gp|credits|free"#, options: [.caseInsensitive])
    private static let balanceRx = try! NSRegularExpression(pattern: #"Current funds:\s*[0-9,]+\s*(?:GP|Credits)(?:\s+[0-9,]+\s*Credits)?"#, options: [.caseInsensitive])
    private static let folderSlotRx = try! NSRegularExpression(pattern: #"[?&]favcat=([0-9])(?=[&#'"\s]|$)"#)
    private static let docLocationRx = try! NSRegularExpression(pattern: #"document\.location\s*=\s*["']([^"']+)["']"#)

    private static let trustedImageSuffixes = ["ehgt.org", "hath.network", "ehwiki.org", "e-hentai.org", "exhentai.org"]

    // MARK: - Catalog

    static func catalog(base: URL, html: String) throws -> Catalog {
        let doc = HTMLDocument.parse(html)
        let itgContainers = doc.all(class: "itg")
        var rawItems: [HTMLNode] = []
        for container in itgContainers {
            rawItems.append(contentsOf: container.all { node in
                node.tag == "tr" || node.hasClass("gl1t") || node.hasClass("gl1e") || node.hasClass("gl1m")
            })
        }

        var seenKeys = Set<String>()
        var galleries: [Gallery] = []
        galleries.reserveCapacity(rawItems.count)
        for item in rawItems {
            var foundURL: GalleryLink?
            let foundAnchor = item.first { node in
                guard node.tag == "a" else { return false }
                let href = node.attr("href")
                guard !href.isEmpty,
                      let resolved = resolve(href, relativeTo: base),
                      let normalized = GalleryLink(resolved)
                else { return false }
                foundURL = normalized
                return true
            }
            guard let anchor = foundAnchor, let normalizedURL = foundURL else { continue }

            let glinkText = item.first(class: "glink")?.text ?? ""
            let title = glinkText.isEmpty ? anchor.text : glinkText
            guard !title.isEmpty else { continue }

            var language = ""
            var highlights: [UInt32] = []
            var colors: [CatalogTag] = []
            var ordinary: [CatalogTag] = []
            let nodes = item.all { $0.hasClass("gt") || $0.hasClass("gtl") || $0.hasClass("gtw") }
            for node in nodes {
                let rgb = TagTools.color(node.attr("style"))
                if let rgb, highlights.count < 4, !highlights.contains(rgb) {
                    highlights.append(rgb)
                }
                let needsTag = rgb != nil || ordinary.count < 6
                guard language.isEmpty || needsTag else { continue }
                let t = node.attr("title")
                let candidate = t.isEmpty ? node.text : t
                if needsTag, let tag = CatalogTag(candidate, color: rgb) {
                    if rgb != nil {
                        if !colors.contains(where: { $0.key == tag.key }) { colors.append(tag) }
                    } else if !ordinary.contains(where: { $0.key == tag.key }) {
                        ordinary.append(tag)
                    }
                }
                guard language.isEmpty else { continue }
                if candidate.hasPrefix("language:") && candidate != "language:translated" && candidate != "language:rewrite" {
                    language = String(candidate.dropFirst("language:".count))
                }
            }

            let cover = extractItemCover(item: item, base: base)
            let category = item.first { $0.hasClass("cn") || $0.hasClass("cs") }?.text ?? ""
            let pages = extractItemPageCount(item: item)
            let rating = parseRating(item.first(class: "ir")?.attr("style") ?? "")
            let posted = item.first { $0.id.hasPrefix("posted_") }?.text ?? ""

            var gallery = Gallery(
                link: normalizedURL,
                title: title,
                cover: cover,
                category: category,
                pages: pages,
                language: language,
                rating: rating,
                posted: posted
            )
            if !highlights.isEmpty { gallery.highlights = highlights }
            if seenKeys.insert(gallery.key).inserted {
                let others = ordinary.filter { plain in !colors.contains { $0.key == plain.key } }
                if !colors.isEmpty || !others.isEmpty { gallery.catalogTags = colors + others }
                galleries.append(gallery)
            }
        }

        if galleries.isEmpty {
            let lowerText = doc.text.lowercased()
            let isEmptyList = [
                "no hits found",
                "no unfiltered results",
                "you do not have any favorites",
                "there are no favorites"
            ].contains { lowerText.contains($0) }
            if !isEmptyList {
                throw pageFailure(base: base, doc: doc, fallback: "站点未返回可识别的画廊列表。")
            }
        }

        let baseHost = base.host?.lowercased()
        let sort = URLComponents(url: base, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "inline_set" }
        func validNavURL(from node: HTMLNode?) -> URL? {
            guard let node else { return nil }
            let href = node.attr("href")
            guard !href.isEmpty,
                  let resolved = resolve(href, relativeTo: base),
                  resolved.isCatSite,
                  resolved.host?.lowercased() == baseHost,
                  resolved != base
            else { return nil }
            if base.path == "/favorites.php", resolved.path == base.path, let sort,
                var target = URLComponents(url: resolved, resolvingAgainstBaseURL: false)
            {
                target.queryItems = (target.queryItems ?? []).filter { $0.name != "inline_set" } + [sort]
                return target.url == base ? nil : target.url
            }
            return resolved
        }

        var firstURL = validNavURL(from: doc.byId("dfirst")) ?? validNavURL(from: doc.byId("ufirst"))
        var prevURL = validNavURL(from: doc.byId("dprev")) ?? validNavURL(from: doc.byId("uprev"))
        var nextURL = validNavURL(from: doc.byId("dnext")) ?? validNavURL(from: doc.byId("unext"))
        var lastURL = validNavURL(from: doc.byId("dlast")) ?? validNavURL(from: doc.byId("ulast"))

        if firstURL == nil || prevURL == nil || nextURL == nil || lastURL == nil {
            for ptt in doc.all(class: "ptt") {
                for anchor in ptt.all(tag: "a") {
                    guard let resolved = validNavURL(from: anchor) else { continue }
                    switch anchor.text {
                    case "1": if firstURL == nil { firstURL = resolved }
                    case "<": if prevURL == nil { prevURL = resolved }
                    case ">": if nextURL == nil { nextURL = resolved }
                    case ">>": if lastURL == nil { lastURL = resolved }
                    default: break
                    }
                }
            }
        }

        var folderBySlot: [Int: FavoriteFolder] = [:]
        for anchor in doc.all(tag: "a") {
            let href = anchor.attr("href")
            guard href.contains("favcat"),
                  let resolved = resolve(href, relativeTo: base),
                  resolved.isCatSite, resolved.host?.lowercased() == baseHost,
                  resolved.path == "/favorites.php",
                  !["dfirst", "ufirst", "dprev", "uprev", "dnext", "unext", "dlast", "ulast"].contains(anchor.id),
                  !["next", "prev", "seek", "jump", "last", "page"].contains(where: { resolved.queryValue(for: $0) != nil }),
                  let slotStr = resolved.queryValue(for: "favcat"),
                  let slot = Int(slotStr),
                  (0...9).contains(slot)
            else { continue }
            if folderBySlot[slot] == nil {
                let label = anchor.text.isEmpty ? "收藏夹 \(slot + 1)" : anchor.text
                folderBySlot[slot] = FavoriteFolder(slot: slot, label: label)
            }
        }
        // Some layouts render the folders as clickable blocks instead of links.
        if base.path == "/favorites.php" {
            for row in doc.all(class: "fp") {
                guard let raw = firstGroup(folderSlotRx, in: row.attr("onclick")),
                      let slot = Int(raw), folderBySlot[slot] == nil else { continue }
                let name = row.all(tag: "div").last?.text ?? ""
                folderBySlot[slot] = FavoriteFolder(slot: slot, label: name.isEmpty ? "收藏夹 \(slot + 1)" : name)
            }
        }
        let folders = folderBySlot.values.sorted { $0.slot < $1.slot }
        let resultCount = doc.first(class: "searchtext")?.text ?? ""

        return Catalog(
            galleries: galleries,
            url: base,
            first: firstURL,
            previous: prevURL,
            next: nextURL,
            last: lastURL,
            folders: folders,
            resultCount: resultCount
        )
    }

    // MARK: - Detail

    static func detail(base: URL, html: String) throws -> GalleryDetail {
        let doc = HTMLDocument.parse(html)
        guard let address = GalleryLink(base) else {
            throw CatError("画廊链接无效。")
        }
        let title = doc.byId("gn")?.text ?? ""
        if title.isEmpty {
            throw pageFailure(base: base, doc: doc, fallback: "找不到画廊，链接可能已失效。")
        }

        var info: [String: String] = [:]
        if let gdd = doc.byId("gdd") {
            for row in gdd.all(tag: "tr") {
                let cells = row.all(tag: "td")
                if cells.count >= 2 {
                    let key = cells[0].text.trimmingCharacters(in: CharacterSet(charactersIn: ": "))
                    info[key] = cells[1].text
                }
            }
        }

        let previews = parsePreviews(base: base, gid: address.gid, doc: doc)
        var cover = ""
        if let gd1 = doc.byId("gd1") {
            for styled in gd1.all(where: { $0.hasAttr("style") }) {
                if let rawUrl = firstGroup(cssImageRx, in: styled.attr("style")),
                   let safe = safeImage(base: base, value: rawUrl) {
                    cover = safe
                    break
                }
            }
            if cover.isEmpty, let img = gd1.first(tag: "img") {
                cover = extractImageURL(base: base, element: img) ?? ""
            }
        }

        var tagGroups: [TagGroup] = []
        if let taglist = doc.byId("taglist") {
            for row in taglist.all(tag: "tr") {
                let ns = (row.first(class: "tc")?.text ?? "").trimmingCharacters(in: CharacterSet(charactersIn: ": "))
                let cells = row.all(tag: "td")
                let tagNodes = cells.count >= 2 ? cells[1].all(tag: "a") : row.all(tag: "a")
                let values = tagNodes.map(\.text).filter { !$0.isEmpty }
                if !values.isEmpty {
                    var group = TagGroup(namespace: ns, tags: values)
                    for node in tagNodes {
                        let tag = node.text
                        group.translations[tag] = TagTools.translation(ns, tag)
                        group.colors[tag] = TagTools.color(node.parent?.attr("style") ?? "")
                            ?? TagTools.color(node.attr("style"))
                    }
                    tagGroups.append(group)
                }
            }
        }

        let archiveRaw = firstGroup(archivePathRx, in: html)?.replacingOccurrences(of: "&amp;", with: "&")
        let archiveURL: URL? = archiveRaw.flatMap { raw in
            guard let resolved = resolve(raw, relativeTo: base),
                  resolved.isCatSite,
                  resolved.host?.lowercased() == base.host?.lowercased()
            else { return nil }
            return resolved
        }

        let rawFav = doc.byId("favcount")?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let favLocalized: String
        if rawFav.isEmpty || rawFav.caseInsensitiveCompare("Never") == .orderedSame {
            favLocalized = ""
        } else if rawFav.caseInsensitiveCompare("Once") == .orderedSame {
            favLocalized = "1 次"
        } else {
            favLocalized = rawFav.replacingOccurrences(of: #"\s*times?$"#, with: " 次", options: [.regularExpression, .caseInsensitive])
        }

        var comments: [GalleryComment] = []
        if let cdiv = doc.byId("cdiv") {
            let blocks = cdiv.all(class: "c1")
            for (idx, block) in blocks.enumerated() {
                guard let bodyEl = block.first(class: "c6") else { continue }
                let body = bodyEl.textWithLineBreaks
                guard !body.isEmpty else { continue }
                let c3 = block.first(class: "c3")
                let authorRaw = c3?.first(tag: "a")?.text ?? ""
                let author = authorRaw.isEmpty ? "匿名" : authorRaw
                let c3Text = c3?.text ?? ""
                let beforeBy = c3Text.components(separatedBy: " by ").first ?? c3Text
                let posted = beforeBy.hasPrefix("Posted on ")
                    ? String(beforeBy.dropFirst("Posted on ".count)).trimmingCharacters(in: .whitespaces)
                    : beforeBy.trimmingCharacters(in: .whitespaces)
                comments.append(GalleryComment(author: author, posted: posted, text: body, index: idx))
            }
            if comments.isEmpty {
                for (idx, el) in cdiv.all(class: "c6").enumerated() {
                    let text = el.textWithLineBreaks
                    if !text.isEmpty {
                        comments.append(GalleryComment(author: "评论", posted: "", text: text, index: idx))
                    }
                }
            }
        }

        let category = doc.byId("gdc")?.first(where: { $0.hasClass("cn") || $0.hasClass("cs") })?.text ?? ""
        let parsedPages = parsePageCount(info["Length"] ?? "")
        let totalPages = parsedPages > 0 ? parsedPages : (previews.keys.max() ?? 0)
        let language = (info["Language"] ?? "").components(separatedBy: " TR").first ?? ""
        let ratingRaw = (doc.byId("rating_label")?.text ?? "").replacingOccurrences(of: "Average: ", with: "")
        let rating = Double(ratingRaw) != nil ? ratingRaw : ""

        var gallery = Gallery(
            link: address,
            title: title,
            cover: cover,
            category: category,
            pages: totalPages,
            language: language,
            rating: rating,
            posted: info["Posted"] ?? ""
        )

        let parsedTags = tagGroups.flatMap { group in
            group.tags.compactMap { CatalogTag("\(group.namespace):\($0)", color: group.colors[$0]) }
        }
        if !parsedTags.isEmpty { gallery.catalogTags = parsedTags }
        gallery.historyUploader = doc.byId("gdn")?.first(tag: "a")?.text
        let favoriteLabel = doc.byId("favoritelink")?.text ?? ""
        return GalleryDetail(
            gallery: gallery,
            originalTitle: doc.byId("gj")?.text ?? "",
            uploader: gallery.historyUploader ?? "",
            size: info["File Size"] ?? "",
            favoritedCount: favLocalized,
            isCloudFavorite: !favoriteLabel.isEmpty && favoriteLabel.caseInsensitiveCompare("Add to Favorites") != .orderedSame,
            ratingCount: doc.byId("rating_count")?.text ?? "",
            tags: tagGroups,
            previews: previews,
            comments: comments,
            archive: archiveURL
        )
    }

    // MARK: - Image Page & ShowPage JSON

    static func image(base: URL, html: String) throws -> ImagePage {
        let parsed = try parseImage(base: base, html: html, requireId: true)
        let showKey = firstGroup(showKeyRx, in: html)
        return ImagePage(image: parsed.image, original: parsed.original, retryKey: parsed.retryKey, showKey: showKey)
    }

    static func showPage(base: URL, data: Data) throws -> ImagePage {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CatError("站点暂时无法按页加载。")
        }
        if let err = json["error"] as? String, !err.isEmpty {
            let lower = err.lowercased()
            if lower.contains("509") || lower.contains("limit") || lower.contains("quota") {
                throw CatError.quota
            }
            throw CatError("站点暂时无法按页加载。")
        }
        let combined = ["i3", "i6", "i7"].compactMap { json[$0] as? String }.joined(separator: "\n")
        return try parseImage(base: base, html: combined, requireId: false)
    }

    private static func parseImage(base: URL, html: String, requireId: Bool) throws -> ImagePage {
        let doc = HTMLDocument.parse(html)
        let imgNode = doc.byId("img") ?? (requireId ? nil : doc.first(tag: "img"))
        guard let imgNode,
              let src = extractImageURL(base: base, element: imgNode),
              let imageURL = resolve(src, relativeTo: base)
        else {
            throw pageFailure(base: base, doc: doc, fallback: "找不到本页图片。")
        }
        let fileName = imageURL.lastPathComponent.lowercased()
        if fileName == "509.gif" || fileName == "509s.gif" {
            throw CatError.quota
        }
        let original = doc.first { $0.tag == "a" && $0.attr("href").contains("fullimg") }
            .flatMap { resolve($0.attr("href"), relativeTo: base) }
            .flatMap { $0.isCatSite ? $0 : nil }
        let retryKey = firstGroup(retryRx, in: html)
        return ImagePage(image: imageURL, original: original, retryKey: retryKey, showKey: nil)
    }

    // MARK: - Image Quota

    static func parseImageQuota(html: String) throws -> ImageQuota {
        let doc = HTMLDocument.parse(html)
        let heading = doc.first { ["h1", "h2", "h3"].contains($0.tag) && $0.text.localizedCaseInsensitiveContains("Image Limits") }
        let sectionText = (heading?.parent?.text).flatMap { $0.isEmpty ? nil : $0 } ?? doc.text
        let lower = sectionText.lowercased()

        if lower.contains("ip-based limits") || lower.contains("currently using ip-based") {
            let unrestricted = lower.contains("no restrictions") || !lower.contains("restricted")
            return ImageQuota(
                mode: unrestricted ? "ip_unrestricted" : "ip_restricted",
                used: 0,
                limit: 0,
                resetCost: 0,
                summary: unrestricted ? "当前为 IP 配额模式，暂无访问限制" : "当前 IP 触发图片访问限制，请稍候或使用官方原包"
            )
        }

        let strongNums = doc.all(class: "homebox")
            .flatMap { $0.all(tag: "strong") }
            .compactMap { Int($0.text.replacingOccurrences(of: ",", with: "")) }

        var used: Int?
        var limit: Int?
        if let m = firstMatch(quotaUsedLimitRx, in: sectionText), m.numberOfRanges >= 3 {
            let ns = sectionText as NSString
            used = Int(ns.substring(with: m.range(at: 1)).replacingOccurrences(of: ",", with: ""))
            limit = Int(ns.substring(with: m.range(at: 2)).replacingOccurrences(of: ",", with: ""))
        }
        if used == nil { used = strongNums.first }
        if limit == nil && strongNums.count >= 2 { limit = strongNums[1] }

        if let u = used, let l = limit, l > 0 {
            let resetCost = firstGroup(quotaResetCostRx, in: sectionText)
                .flatMap { Int($0.replacingOccurrences(of: ",", with: "")) } ?? 0
            return ImageQuota(
                mode: "account",
                used: u,
                limit: l,
                resetCost: resetCost,
                summary: "已用 \(u) / \(l)"
            )
        }

        if let error = accessFailure(doc: doc, privateSite: false) { throw error }
        let cleaned = sectionText.replacingOccurrences(of: "Image Limits", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleaned.isEmpty && !lower.contains("log in") && !lower.contains("logged in") {
            return ImageQuota(mode: "ip_unrestricted", used: 0, limit: 0, resetCost: 0, summary: String(cleaned.prefix(120)))
        }
        throw CatError("暂时无法读取图片配额，请检查登录状态。")
    }

    // MARK: - Cloud Favorites Popup

    // The popup can put the radio, color swatch and name in separate cells without a label.
    private static func favoriteLabel(for input: HTMLNode, labels: [HTMLNode]) -> String {
        if !input.id.isEmpty, let label = labels.first(where: { $0.attr("for") == input.id }), !label.text.isEmpty {
            return label.text
        }
        for case let row? in [input.parent, input.parent?.parent] {
            guard ["label", "div", "span", "p", "li", "td", "tr"].contains(row.tag),
                row.all(tag: "input").count == 1, row.all(tag: "textarea").isEmpty
            else { continue }
            let text = row.text
            if !text.isEmpty { return text }
        }
        return ""
    }

    static func favoriteOptions(html: String) throws -> FavoriteOptions {
        let doc = HTMLDocument.parse(html)
        let inputs = doc.all(tag: "input")
        let labels = doc.all(tag: "label")

        var seenSlots = Set<Int>()
        var folders: [FavoriteFolder] = []
        var checkedSlot: Int?
        var hasFavdel = false

        for input in inputs where input.attr("name") == "favcat" {
            let val = input.attr("value")
            if val.caseInsensitiveCompare("favdel") == .orderedSame {
                hasFavdel = true
                continue
            }
            guard let slot = Int(val), (0...9).contains(slot) else { continue }
            if input.hasAttr("checked") {
                checkedSlot = slot
            }
            guard seenSlots.insert(slot).inserted else { continue }
            let labelText = favoriteLabel(for: input, labels: labels)
            folders.append(FavoriteFolder(slot: slot, label: labelText.isEmpty ? "收藏夹 \(slot + 1)" : labelText))
        }

        if folders.isEmpty {
            if let error = accessFailure(doc: doc, privateSite: false) { throw error }
            throw CatError("站点没有返回可识别的云端收藏夹，请稍后重试。")
        }

        let applyValue = inputs.first { $0.attr("name") == "apply" }?.attr("value") ?? ""
        let isFavorited = hasFavdel || applyValue.caseInsensitiveCompare("Apply Changes") == .orderedSame
        guard !isFavorited || checkedSlot != nil else {
            throw CatError("无法确认当前收藏分类，请稍后重试。")
        }
        let field = doc.all(tag: "textarea").first { $0.attr("name") == "favnote" }
        let note = field?.children.map { $0.textContent }.joined() ?? ""
        return FavoriteOptions(
            folders: folders.sorted { $0.slot < $1.slot },
            selected: isFavorited ? checkedSlot : nil,
            note: normalizedFavoriteNote(note)
        )
    }

    static func normalizedFavoriteNote(_ note: String) -> String {
        note.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Official Archive

    static func archiveOptions(base: URL, html: String) throws -> ArchiveOptions {
        let doc = HTMLDocument.parse(html)
        var options: [ArchiveOption] = []

        for form in doc.all(tag: "form") {
            let dltype = form.all(tag: "input").first { $0.attr("name") == "dltype" }?.attr("value") ?? ""
            guard dltype == "org" || dltype == "res" else { continue }
            let dlcheckRaw = form.all(tag: "input").first { $0.attr("name") == "dlcheck" }?.attr("value") ?? ""
            let label = dlcheckRaw.isEmpty
                ? (dltype == "org" ? "Download Original Archive" : "Download Resample Archive")
                : dlcheckRaw

            let scopeNode: HTMLNode? = {
                if let p = form.parent, !p.all(tag: "strong").isEmpty { return p }
                return form.parent?.parent
            }()
            let strongValues = scopeNode?.all(tag: "strong").map(\.text) ?? []
            let size = strongValues.first { firstMatch(archiveSizeRx, in: $0) != nil } ?? ""
            let cost = strongValues.first { $0 != size && firstMatch(archiveCostRx, in: $0) != nil } ?? "费用由站点结算"
            options.append(ArchiveOption(type: dltype, description: label, size: size, cost: cost))
        }

        if options.isEmpty {
            throw pageFailure(base: base, doc: doc, fallback: "未找到可用的官方归档。")
        }
        let docText = doc.text
        let balance = firstMatch(balanceRx, in: docText).map { (docText as NSString).substring(with: $0.range) } ?? ""
        return ArchiveOptions(url: base, options: options, balance: balance)
    }

    static func archiveDownloadURL(base: URL, html: String) throws -> URL {
        let doc = HTMLDocument.parse(html)
        let rawFromContinue = doc.byId("continue")?.first(tag: "a")?.attr("href")
        let rawFromLink = doc.all(tag: "a").first { $0.attr("href").contains("/archive/") }?.attr("href")
        let rawFromScript = firstGroup(docLocationRx, in: html)?.replacingOccurrences(of: "&amp;", with: "&")

        guard let raw = [rawFromContinue, rawFromLink, rawFromScript].compactMap({ $0 }).first(where: { !$0.isEmpty }),
              let resolved = resolve(raw, relativeTo: base)
        else {
            throw pageFailure(base: base, doc: doc, fallback: "站点未返回下载链接，请检查归档和账户余额。")
        }
        return resolved.settingQueryItem(name: "start", value: "1")
    }

    // MARK: - Error Classification

    /// Only classify an error page. A normal gallery can contain "Log In" navigation or user comments.
    static func accessFailure(doc: HTMLNode, privateSite: Bool) -> CatError? {
        let text = doc.text.lowercased()
        if doc.byId("challenge-form") != nil || doc.byId("challenge-stage") != nil ||
            text.contains("verify you are human") || text.contains("performing security verification") ||
            text.contains("正在进行安全验证") || doc.first(tag: "title")?.text.lowercased().hasPrefix("just a moment") == true {
            return .challenge
        }
        if text.contains("temporarily banned") {
            return CatError("当前网络暂时受到站点限制，请稍后重试。")
        }
        if text.contains("bandwidth exceeded") {
            return .quota
        }
        if text.contains("requires you to log on") || text.contains("must be logged in") ||
            text.contains("you must log in") || text.contains("please log in to") ||
            doc.first(where: { $0.tag == "input" && $0.attr("type").lowercased() == "password" }) != nil {
            return privateSite ? .privateDenied : .loginRequired
        }
        return nil
    }

    static func pageFailure(base: URL, doc: HTMLNode, fallback: String) -> CatError {
        let privateSite = base.host?.lowercased() == Site.private.host
        if let error = accessFailure(doc: doc, privateSite: privateSite) { return error }
        if privateSite && doc.text.isEmpty {
            return CatError("里站返回空白。请检查账号权限和里站通行证。")
        }
        return CatError(fallback)
    }

    // MARK: - Safe Image & Internal Helpers

    static func safeImage(base: URL, value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = resolve(trimmed, relativeTo: base) else { return nil }
        guard url.scheme?.lowercased() == "https",
              url.user == nil,
              url.password == nil,
              let host = url.host?.lowercased()
        else { return nil }
        let trusted = url.isCatSite || isPublicIPLiteral(host) ||
            trustedImageSuffixes.contains { host == $0 || host.hasSuffix(".\($0)") }
        return trusted ? url.absoluteString : nil
    }

    private static func parsePreviews(base: URL, gid: String, doc: HTMLNode) -> [Int: GalleryPreview] {
        guard let gdt = doc.byId("gdt") else { return [:] }

        var result: [Int: GalleryPreview] = [:]
        for anchor in gdt.all(tag: "a") {
            let href = anchor.attr("href")
            guard !href.isEmpty,
                  let link = resolve(href, relativeTo: base),
                  link.isCatSite,
                  link.host?.lowercased() == base.host?.lowercased()
            else { continue }
            let parts = link.pathComponents.filter { $0 != "/" }
            guard parts.count >= 3, parts[0] == "s" else { continue }
            let pair = parts[2].split(separator: "-", maxSplits: 1)
            guard pair.count == 2, String(pair[0]) == gid, let page = Int(pair[1]), page > 0 else { continue }

            func hasImage(_ node: HTMLNode) -> Bool {
                node.attr("style").range(of: "url(", options: .caseInsensitive) != nil
            }
            let styled = anchor.first(where: hasImage) ?? (hasImage(anchor) ? anchor : anchor.parent)
            let style = styled?.attr("style") ?? ""
            var image = ""
            var sprite: SpriteRect?
            if let rawCSS = firstGroup(cssImageRx, in: style), let safe = safeImage(base: base, value: rawCSS) {
                image = safe
                sprite = previewRect(style)
            } else if let img = anchor.first(tag: "img"), let safe = extractImageURL(base: base, element: img) {
                image = safe
            }
            result[page] = GalleryPreview(page: page, url: link, image: image, sprite: sprite)
        }
        return result
    }

    private static func previewRect(_ style: String) -> SpriteRect? {
        guard let xy = firstMatch(coordinatesRx, in: style) else { return nil }
        let css = style as NSString
        func offset(_ index: Int) -> Int? {
            let token = css.substring(with: xy.range(at: index))
            return Int(token.count > 2 ? String(token.dropLast(2)) : token)
        }
        guard let x = offset(1), let y = offset(2), x <= 0, y <= 0 else { return nil }
        var width = 0, height = 0
        for m in dimensionsRx.matches(in: style, range: NSRange(location: 0, length: css.length)) {
            guard let length = Int(css.substring(with: m.range(at: 2))) else { continue }
            if css.substring(with: m.range(at: 1)).lowercased() == "width" { width = length } else { height = length }
        }
        guard width > 0, height > 0 else { return nil }
        return SpriteRect(x: -x, y: -y, width: width, height: height)
    }

    private static func extractItemCover(item: HTMLNode, base: URL) -> String {
        var found = ""
        _ = item.first { container in
            guard container.hasClass("glthumb") || container.hasClass("gl3t") || container.hasClass("gl1e") else { return false }
            _ = container.first { img in
                guard img.tag == "img", let url = extractImageURL(base: base, element: img) else { return false }
                found = url
                return true
            }
            return !found.isEmpty
        }
        if !found.isEmpty { return found }
        _ = item.first { img in
            guard img.tag == "img", let url = extractImageURL(base: base, element: img) else { return false }
            found = url
            return true
        }
        return found
    }

    private static func extractImageURL(base: URL, element: HTMLNode) -> String? {
        for key in ["data-src", "src", "data-original"] {
            let value = element.attr(key)
            if !value.isEmpty, let safe = safeImage(base: base, value: value) {
                return safe
            }
        }
        return nil
    }

    private static func extractItemPageCount(item: HTMLNode) -> Int {
        // First search leaf elements whose own text is strictly "<N> pages" so timestamps never contaminate the count.
        var exactCount = 0
        _ = item.first { node in
            guard node.tag == "div" || node.tag == "td" || node.tag == "span" else { return false }
            let hasElementChild = node.children.contains { $0.tag != "#text" }
            guard !hasElementChild else { return false }
            let txt = node.text
            guard !txt.isEmpty, txt.count <= 24, let raw = firstGroup(exactPageCountRx, in: txt) else { return false }
            if let value = Int(raw.replacingOccurrences(of: ",", with: "")), value > 0 {
                exactCount = value
                return true
            }
            return false
        }
        if exactCount > 0 { return exactCount }
        return parsePageCount(item.text)
    }

    private static func parsePageCount(_ text: String) -> Int {
        guard let raw = firstGroup(pageCountRx, in: text) else { return 0 }
        return Int(raw.replacingOccurrences(of: ",", with: "")) ?? 0
    }

    private static func parseRating(_ style: String) -> String {
        guard let m = firstMatch(ratingPosRx, in: style), m.numberOfRanges >= 3 else { return "" }
        let ns = style as NSString
        guard let x = Int(ns.substring(with: m.range(at: 1))),
              let y = Int(ns.substring(with: m.range(at: 2))) else { return "" }
        let raw = 5.0 + Double(x) / 16.0 - (y <= -20 ? 0.5 : 0.0)
        let clamped = min(5.0, max(0.0, raw))
        return String(format: "%.1f", clamped)
    }

    private static func resolve(_ href: String, relativeTo base: URL) -> URL? {
        URL(string: href, relativeTo: base)?.absoluteURL
    }

    private static func firstMatch(_ regex: NSRegularExpression, in text: String) -> NSTextCheckingResult? {
        let ns = text as NSString
        return regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length))
    }

    private static func firstGroup(_ regex: NSRegularExpression, in text: String) -> String? {
        guard let m = firstMatch(regex, in: text), m.numberOfRanges >= 2 else { return nil }
        let r = m.range(at: 1)
        guard r.location != NSNotFound else { return nil }
        return (text as NSString).substring(with: r)
    }
}

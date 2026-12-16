import SwiftUI

/// Keep the label, indicator and remaining row space inside one keyboard-focusable button.
struct FullRowDisclosureStyle: DisclosureGroupStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                    configuration.isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(configuration.isExpanded ? 90 : 0))
                        .frame(width: 12)
                        .accessibilityHidden(true)
                    configuration.label
                }
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .allowsWindowActivationEvents()
            .accessibilityValue(configuration.isExpanded ? "已展开" : "已折叠")
            if configuration.isExpanded {
                VStack(alignment: .leading, spacing: 8) { configuration.content }
                    .padding(.leading, 18)
                    .padding(.bottom, 8)
            }
        }
    }
}

extension Gallery {
    fileprivate var accessSite: Site { galleryAddress(url)?.host == Site.private.host ? .private : .public }
}

private struct TagRows: Layout {
    private let spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        _ = arrange(subviews, width: bounds.width, origin: bounds.origin)
    }

    private func arrange(_ subviews: Subviews, width: CGFloat, origin: CGPoint? = nil) -> CGSize {
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var used: CGFloat = 0
        for view in subviews {
            var size = view.sizeThatFits(.unspecified)
            if size.width > width {
                size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
            }
            if x > 0 && x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            if let origin {
                view.place(at: CGPoint(x: origin.x + x, y: origin.y + y), proposal: ProposedViewSize(size))
            }
            used = max(used, x + size.width)
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }
        return CGSize(width: min(width, used), height: y + rowHeight)
    }
}

struct InspectorTags: View {
    let groups: [TagGroup]
    let search: (String) -> Void

    var body: some View {
        if groups.allSatisfy({ $0.colors.isEmpty }) {
            Text("本页无配色标签。可在「设置 → 账号」中配置。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        ForEach(groups) { group in
            VStack(alignment: .leading, spacing: 5) {
                Text(namespaceLabel(group.namespace)).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                TagRows {
                    ForEach(group.tags, id: \.self) { tag in
                        Button {
                            search(group.query(for: tag))
                        } label: {
                            TagLabel(group: group, tag: tag).multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint(group.colors[tag] == nil ? "搜索标签" : "已配色，搜索标签")
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct Inspector: View {
    let model: MacModel
    @Environment(\.openWindow) private var open
    let gallery: Gallery
    let search: (String) -> Void
    let showDownloads: () -> Void
    let favoriteChanged: (Gallery, Int?) -> Void
    let loginToFavorite: (Gallery) -> Void
    @State private var detail: GalleryDetail?
    @State private var error: String?
    @State private var overview = 0
    @State private var reload = 0
    @State private var editing = false
    @State private var archiving = false
    @State private var clearing = false
    @State private var loadedOverview = 0
    @State private var writing = false
    @State private var busy = false
    private var book: Gallery { detail?.gallery ?? gallery }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    if !book.cover.isEmpty {
                        Cover(model: model, gallery: book, pixels: 224, allowRetry: true).frame(width: 68, height: 96)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(book.title).font(.title3.bold()).textSelection(.enabled).fixedSize(
                            horizontal: false, vertical: true)
                        if let detail, !detail.originalTitle.isEmpty, detail.originalTitle != book.title {
                            Text(detail.originalTitle).foregroundStyle(.secondary).textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let detail, !detail.uploader.isEmpty {
                            Button(detail.uploader) { search("uploader:\"\(detail.uploader)\"") }.buttonStyle(.link)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        CategoryDot(gallery: book)
                        Text(
                            [
                                book.categoryLabel, book.languageLabel, book.pages > 0 ? "\(book.pages) 页" : "",
                                detail?.size ?? "",
                            ].filter { !$0.isEmpty }.joined(separator: " · "))
                    }
                    if !book.posted.isEmpty { Text(book.posted) }
                    if let detail {
                        HStack(spacing: 6) {
                            if !book.rating.isEmpty {
                                Label(book.rating, systemImage: "star.fill")
                                if !detail.ratingCount.isEmpty { Text("(\(detail.ratingCount))") }
                            }
                            if !detail.favoritedCount.isEmpty { Text("收藏 \(detail.favoritedCount)") }
                        }
                    }
                }.monospacedDigit().foregroundStyle(.secondary)
                controls
                if busy && detail == nil { ProgressView().controlSize(.small) }
                if let error {
                    Text(error)
                    Button("重试") { reload += 1 }
                }
                if let detail {
                    if model.session.connected || !detail.tags.isEmpty || !detail.comments.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            if !detail.tags.isEmpty {
                                DisclosureGroup("标签") {
                                    InspectorTags(
                                        groups: detail.tags.map {
                                            $0.fillingMissingColors(
                                                from: gallery.catalogTags,
                                                palette: model.tagPalette.values(for: model.session))
                                        },
                                        search: search)
                                }
                            }
                            if model.session.connected || !detail.comments.isEmpty {
                                DisclosureGroup("评论（\(detail.comments.count)）") {
                                    if model.session.connected {
                                        Button("写评论", systemImage: "square.and.pencil") { writing = true }
                                    }
                                    ForEach(detail.comments) { comment in
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(comment.author).font(.headline)
                                            Text(comment.posted).font(.caption).foregroundStyle(.secondary)
                                            Text(comment.text).textSelection(.enabled).fixedSize(
                                                horizontal: false, vertical: true)
                                            if comment.id != detail.comments.last?.id { Divider() }
                                        }
                                    }
                                }
                            }
                        }.disclosureGroupStyle(FullRowDisclosureStyle())
                    }
                    InspectorPreviews(
                        detail: detail, loadedOverview: loadedOverview, busy: busy,
                        model: model, overview: $overview)
                }
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: "\(overview)-\(reload)-\(model.cloudRevision)-\(model.networkRevision)") { await load() }
        .task(id: model.session.cacheKey) {
            await model.tagPalette.load(session: model.session, repository: model.repository)
        }
        .onChange(of: gallery.catalogTags) {
            guard let current = detail?.gallery else { return }
            detail?.gallery = current.libraryDisplay(model.tagPalette.values(for: model.session))
        }
        .onChange(of: model.sessionRevision) {
            if error != nil { reload += 1 }
        }
        .sheet(isPresented: $writing) {
            CloudInputSheet { _, text in
                try await model.repository.postComment(gallery: book, text: text, session: model.session)
                reload += 1
            }
        }
        .sheet(isPresented: $editing) { CloudEditor(model: model, gallery: book, changed: favoriteChanged) }
        .sheet(isPresented: $archiving) { ArchiveSheet(model: model, gallery: book, archiveURL: detail?.archive) }
        .alert("清除阅读进度？", isPresented: $clearing) {
            Button("清除", role: .destructive) { model.forget(book) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("下次从第 1 页开始。清除操作会同步到已连接的设备。")
        }
    }

    private func load() async {
        busy = true
        error = nil
        defer { if !Task.isCancelled { busy = false } }
        let session = model.session
        let index = overview
        let minutes = model.preferences.metaMinutes
        do {
            if reload == 0,
                let cached = await model.repository.cachedDetail(
                    gallery: gallery, overview: index, session: session, metaMinutes: minutes
                )
            {
                guard !Task.isCancelled, model.session.member == session.member, index == overview else { return }
                var displayed = cached.detail
                displayed.gallery = displayed.gallery.withTags(from: gallery)
                detail = displayed
                loadedOverview = index
                if cached.fresh { return }
            }
            var result = try await model.readWithAccess(on: gallery.accessSite) { current, renewed in
                try await model.repository.detail(
                    gallery: gallery, overview: index, session: current,
                    metaMinutes: minutes, fresh: reload != 0 || renewed)
            }
            guard !Task.isCancelled, model.session.member == session.member, index == overview else { return }
            result.gallery = result.gallery.withTags(from: gallery)
            detail = result
            loadedOverview = index
        } catch {
            guard !Task.isCancelled, model.session.member == session.member, index == overview else { return }
            self.error = error.userMessage
        }
    }

    private var controls: some View {
        let favorite = model.entries[book.key]?.favorite == true
        let signedIn = model.session.connected && !model.loginExpired
        let cloud = signedIn && detail?.isCloudFavorite == true
        let page = model.entries[book.key]?.page ?? 0
        let done = model.queue.complete(book.key)
        let count = model.queue.counts[book.key] ?? 0
        let downloading = model.queue.busy(book.key)
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                open(value: Book.gallery(book, offline: done, start: nil))
            } label: {
                Label(page > 0 ? "续读第 \(page) 页" : "开始阅读", systemImage: "book")
                    .frame(maxWidth: .infinity)
            }.controlSize(.large).buttonStyle(.borderedProminent).disabled(book.pages == 0)
            HStack(spacing: 8) {
                Button(favorite ? "取消收藏" : "本地收藏", systemImage: favorite ? "heart.fill" : "heart") {
                    model.toggle(book)
                }.help(favorite ? "取消本地收藏" : "加入本地收藏")
                Button(cloud ? "更改云端收藏" : "云端收藏", systemImage: cloud ? "checkmark.icloud.fill" : "icloud") {
                    if signedIn { editing = true } else { loginToFavorite(book) }
                }.help(signedIn ? "编辑云端收藏" : "登录后加入云端收藏")
                Button(
                    done ? "查看下载" : downloading ? "暂停下载" : "下载",
                    systemImage: done ? "checkmark.circle" : downloading ? "pause.circle" : "arrow.down.circle"
                ) {
                    if done {
                        showDownloads()
                    } else if downloading {
                        model.queue.pause(book.key)
                    } else {
                        model.enqueue(book)
                    }
                }
                .disabled(model.queue.locked(book.key) || book.pages == 0)
                .help(done ? "查看下载" : downloading ? "暂停下载" : "离线下载")
                Button("官方归档", systemImage: "archivebox") { archiving = true }
                    .disabled(detail?.archive == nil).help("查看官方原包与费用")
                Spacer(minLength: 0)
                if let url = galleryAddress(book.url) { ShareLink(item: url) }
                Menu {
                    Button("刷新详情", systemImage: "arrow.clockwise") { reload += 1 }.disabled(busy)
                    if page > 1 {
                        Button("从第 1 页开始读") { open(value: Book.gallery(book, offline: done, start: 1)) }
                    }
                    if page > 0 {
                        Button("清除阅读进度…", role: .destructive) { clearing = true }
                    }
                    if model.queue.records[book.key] != nil { Button("查看下载", action: showDownloads) }
                    if let url = galleryAddress(book.url) {
                        Divider()
                        Button("复制链接") { book.copyLink() }
                        Link("在浏览器中打开", destination: url)
                    }
                } label: {
                    Label("更多操作", systemImage: "ellipsis.circle")
                }.fixedSize()
            }.labelStyle(.iconOnly)
            if model.queue.records[book.key] != nil && !done {
                HStack {
                    ProgressView(value: Double(count), total: Double(max(1, book.pages)))
                    Button("\(count) / \(book.pages) 页", action: showDownloads).buttonStyle(.link)
                }.monospacedDigit()
                if let failure = model.queue.errors[book.key] {
                    Text(failure).font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }

}

private struct InspectorPreviews: View {
    let detail: GalleryDetail
    let loadedOverview: Int
    let busy: Bool
    let model: MacModel
    @Binding var overview: Int
    @Environment(\.openWindow) private var open

    var body: some View {
        let book = detail.gallery
        let pages = detail.previews.values.sorted { $0.page < $1.page }
        if let last = pages.last {
            Divider()
            HStack {
                Text("预览").font(.headline)
                Text("\(pages.first?.page ?? 1)–\(last.page) / \(book.pages)").monospacedDigit()
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("上一组", systemImage: "chevron.left") { overview = loadedOverview - 1 }.disabled(
                    loadedOverview == 0 || busy)
                Button("下一组", systemImage: "chevron.right") { overview = loadedOverview + 1 }.disabled(
                    last.page >= book.pages || busy)
            }.labelStyle(.iconOnly)
            // A common cell aspect keeps page numbers aligned in mixed portrait/landscape rows.
            let ratios = pages.compactMap(\.sprite).filter { $0.width > 0 && $0.height > 0 }
                .map { CGFloat($0.width) / CGFloat($0.height) }.sorted()
            let aspect = ratios.isEmpty ? 0.72 : min(1.8, max(0.56, ratios[ratios.count / 2]))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 12)], spacing: 12) {
                ForEach(pages) { preview in
                    Thumbnail(model: model, preview: preview, aspect: aspect) {
                        open(value: Book.gallery(book, offline: model.queue.complete(book.key), start: preview.page))
                    }
                }
            }
        }
    }
}

struct PagePreview: View {
    let image: NSImage?
    let number: Int
    let aspect: CGFloat
    var failed = false

    var body: some View {
        VStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 6).fill(.quaternary).aspectRatio(aspect, contentMode: .fit)
                .overlay {
                    if let image {
                        Image(nsImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 6))
                    } else {
                        Image(systemName: failed ? "arrow.clockwise" : "photo").foregroundStyle(.secondary)
                    }
                }
            Text("\(number)").monospacedDigit().font(.caption)
        }.contentShape(Rectangle())
    }
}

private struct Thumbnail: View {
    let model: MacModel
    let preview: GalleryPreview
    let aspect: CGFloat
    let read: () -> Void
    @State private var image: NSImage?
    @State private var failed = false
    @State private var retry = 0

    var body: some View {
        Button {
            if failed { retry += 1 } else { read() }
        } label: {
            PagePreview(image: image, number: preview.page, aspect: aspect, failed: failed)
        }.buttonStyle(.plain)
            .accessibilityLabel(failed ? "重试加载第 \(preview.page) 页预览" : "阅读第 \(preview.page) 页")
            .contextMenu { Button("阅读第 \(preview.page) 页", action: read) }
            .onChange(of: model.sessionRevision) { if failed { retry += 1 } }
            .task(id: "\(preview.url.absoluteString)|\(retry)|\(model.networkRevision)") {
                image = nil
                failed = false
                // Avoid starting sprite fetches for a selection that changes during a quick scan.
                if retry == 0 {
                    try? await Task.sleep(for: .milliseconds(75))
                    guard !Task.isCancelled else { return }
                }
                let value = await model.repository.thumbnailImage(preview: preview, session: model.session)
                guard !Task.isCancelled else { return }
                image = value
                failed = value == nil
            }
    }
}

struct CloudEditor: View {
    let model: MacModel
    @Environment(\.dismiss) private var dismiss
    let gallery: Gallery
    let changed: (Gallery, Int?) -> Void
    @State private var options: FavoriteOptions?
    @State private var slot = 0
    @State private var note = ""
    @State private var submission: Task<Void, Never>?
    @State private var removing = false
    @State private var failure: CatalogFailure?
    @State private var retry = 0
    @State private var loadedMember: String?
    @State private var login = false

    private var requiresLogin: Bool {
        !model.session.connected || model.loginExpired || failure?.issue == .loginRequired
            || failure?.issue == .challenge
    }

    private var busy: Bool { submission != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("云端收藏").font(.headline)
            Text(gallery.title).lineLimit(2).foregroundStyle(.secondary)
            if let options, loadedMember == model.session.member {
                Picker("收藏夹", selection: $slot) {
                    ForEach(CloudFolderOrder(member: model.session.member).ordered(options.folders)) { folder in
                        Text(folder.displayName).tag(folder.slot)
                    }
                }
                TextField("备注", text: $note, axis: .vertical).lineLimit(2...5).textFieldStyle(.roundedBorder)
                    .onChange(of: note) { if note.count > 200 { note = String(note.prefix(200)) } }
                Text("\(note.count) / 200").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .trailing)
            } else if failure == nil && !requiresLogin {
                ProgressView("正在获取收藏夹…").frame(maxWidth: .infinity)
            }
            if let failure {
                Label(failure.message, systemImage: "exclamationmark.icloud")
                    .fixedSize(horizontal: false, vertical: true)
            }
            if requiresLogin {
                Button("重新登录…") { login = true }
            } else if options == nil && failure != nil {
                Button("重试") { retry += 1 }
            }
            HStack {
                if options?.selected != nil {
                    Button("移出…", role: .destructive) { removing = true }.disabled(requiresLogin)
                }
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") { save(slot) }.keyboardShortcut(.defaultAction)
                    .disabled(
                        requiresLogin || options?.folders.contains { $0.slot == slot } != true
                            || loadedMember != model.session.member)
            }
        }.frame(width: 350).padding(24).disabled(busy).interactiveDismissDisabled(busy)
            .confirmationDialog("移出云端收藏？", isPresented: $removing) {
                Button("移出", role: .destructive) { save(nil) }
            } message: {
                Text("此画廊的云端收藏和备注将从所有设备移除。本地收藏和下载不受影响。")
            }
            .sheet(isPresented: $login) { WebLogin(model: model) }
            .onChange(of: model.session.member) { dismiss() }
            .onChange(of: model.sessionRevision) {
                // Only retry the initial read. Once loaded, the note and folder belong to this draft.
                if options == nil {
                    retry += 1
                } else if failure?.issue == .loginRequired || failure?.issue == .challenge {
                    failure = nil
                }
            }
            .onDisappear { submission?.cancel() }
            .task(id: "\(model.networkRevision)-\(retry)") { await load() }
    }

    private func report(_ error: Error, for member: String) {
        guard !Task.isCancelled, model.session.member == member else { return }
        failure = CatalogFailure(error, site: gallery.accessSite, publicVerified: model.account.publicVerified)
    }

    private func load() async {
        guard options == nil, model.session.connected, !model.loginExpired else { return }
        let member = model.session.member
        failure = nil
        do {
            let result = try await model.readWithAccess(on: gallery.accessSite) { current, _ in
                try await model.repository.favoriteOptions(gallery: gallery, session: current)
            }
            guard !Task.isCancelled, model.session.member == member else { return }
            slot = result.selected ?? result.folders.first?.slot ?? 0
            note = result.note
            loadedMember = member
            options = result
        } catch {
            report(error, for: member)
        }
    }

    private func save(_ value: Int?) {
        guard !busy, !requiresLogin, let member = loadedMember, member == model.session.member else { return }
        failure = nil
        let submittedNote = value == nil ? "" : note
        submission = Task {
            defer { submission = nil }
            do {
                // Resolve any pending renewal before the single POST. Never replay a write.
                try await model.prepareAccess(to: gallery)
                let current = model.session
                guard !Task.isCancelled, current.member == member, !model.loginExpired else { return }
                try await model.repository.updateFavorite(
                    gallery: gallery, slot: value, note: submittedNote, session: current)
                guard !Task.isCancelled, model.session.member == member else { return }
                changed(gallery, value)
                dismiss()
            } catch {
                report(error, for: member)
            }
        }
    }
}

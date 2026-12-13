import SwiftUI

struct DownloadsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var deleteTarget: DownloadRecord? = nil
    @State private var exportURL: URL? = nil
    @State private var exportingKey: String? = nil

    private var records: [DownloadRecord] {
        appState.downloads.values.sorted { $0.addedAt > $1.addedAt }
    }

    private var archiveItems: [ArchiveDownloadItem] {
        appState.downloadManager.sortedArchiveItems
    }

    private var activeCount: Int {
        appState.downloadManager.totalActiveDownloadCount
    }

    private var doneCount: Int {
        let doneGalleries = records.filter { rec in
            let c = appState.downloadManager.progressByKey[rec.gallery.key]?.completedPages ?? 0
            return rec.gallery.pages > 0 && c >= rec.gallery.pages
        }.count
        let doneArchives = archiveItems.filter { $0.status == .completed }.count
        return doneGalleries + doneArchives
    }

    private var columns: [GridItem] {
        if horizontalSizeClass == .regular {
            return [GridItem(.adaptive(minimum: 340), spacing: 14)]
        }
        return [GridItem(.flexible())]
    }

    var body: some View {
        Group {
            if records.isEmpty && archiveItems.isEmpty {
                ContentUnavailableView(
                    "还没有离线画廊",
                    systemImage: "arrow.down.circle",
                    description: Text("在画廊详情点击「离线下载」或「官方归档下载」，支持系统后台静默下载与导出 CBZ / ZIP。")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(CatTheme.canvas)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("下载中 \(activeCount) · 已完成 \(doneCount) · 共 \(records.count + archiveItems.count) 项")
                            .font(.footnote)
                            .monospacedDigit()
                            .foregroundStyle(CatTheme.inkSecondary)

                        if !archiveItems.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("官方归档（系统后台下载）")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(CatTheme.inkSecondary)

                                LazyVGrid(columns: columns, spacing: 10) {
                                    ForEach(archiveItems) { item in
                                        ArchiveDownloadCardView(
                                            item: item,
                                            fileURL: appState.downloadManager.archiveFileURL(for: item),
                                            onShare: { url in exportURL = url },
                                            onCancel: { appState.downloadManager.cancelArchiveDownload(id: item.id) },
                                            onDelete: { appState.downloadManager.removeArchiveItem(id: item.id) }
                                        )
                                    }
                                }
                            }
                        }

                        if !records.isEmpty {
                            if !archiveItems.isEmpty {
                                Text("离线阅读画廊")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(CatTheme.inkSecondary)
                                    .padding(.top, 2)
                            }
                            LazyVGrid(columns: columns, spacing: 12) {
                                ForEach(records) { record in
                                    DownloadCardView(
                                        record: record,
                                        snapshot: appState.downloadManager.progressByKey[record.gallery.key] ?? DownloadProgressSnapshot(),
                                        isExporting: exportingKey == record.gallery.key,
                                        onRead: { appState.openReader(gallery: record.gallery, offline: true) },
                                        onDetail: { appState.openDetail(record.gallery) },
                                        onArchive: { appState.openDetail(record.gallery, openArchive: true) },
                                        onPause: { appState.downloadManager.pause(key: record.gallery.key) },
                                        onResume: { appState.enqueueDownload(gallery: record.gallery) },
                                        onExport: { ext in startExport(record: record, ext: ext) },
                                        onDelete: { deleteTarget = record }
                                    )
                                }
                            }
                        }
                    }
                    .padding(.horizontal, horizontalSizeClass == .regular ? 20 : 14)
                    .padding(.vertical, 12)
                }
                .background(CatTheme.canvas)
            }
        }
        .navigationTitle("下载")
        .navigationBarTitleDisplayMode(.large)
        .alert("移除离线下载？", isPresented: Binding(
            get: { deleteTarget != nil },
            set: { if !$0 { deleteTarget = nil } }
        )) {
            Button("取消", role: .cancel) { deleteTarget = nil }
            Button("移除", role: .destructive) {
                if let target = deleteTarget {
                    appState.deleteDownload(target)
                }
                deleteTarget = nil
            }
        } message: {
            if let target = deleteTarget {
                Text("将删除「\(target.gallery.title)」的本地离线图片文件。")
            }
        }
        .sheet(isPresented: Binding(
            get: { exportURL != nil },
            set: { if !$0 { exportURL = nil } }
        )) {
            if let url = exportURL {
                ShareSheet(items: [url])
                    .presentationDetents([.medium, .large])
            }
        }
    }

    private func startExport(record: DownloadRecord, ext: String) {
        guard exportingKey == nil else { return }
        exportingKey = record.gallery.key
        Task {
            defer { exportingKey = nil }
            do {
                let url = try await appState.repository.exportOfflineArchive(record: record, fileExtension: ext)
                exportURL = url
            } catch {
                appState.showToast(error.userMessage)
            }
        }
    }
}

private struct DownloadCardView: View {
    let record: DownloadRecord
    let snapshot: DownloadProgressSnapshot
    let isExporting: Bool
    let onRead: () -> Void
    let onDetail: () -> Void
    let onArchive: () -> Void
    let onPause: () -> Void
    let onResume: () -> Void
    let onExport: (String) -> Void
    let onDelete: () -> Void

    private var gallery: Gallery { record.gallery }
    private var total: Int { gallery.pages }
    private var completed: Int { min(total, snapshot.completedPages) }
    private var finished: Bool { total > 0 && completed >= total }
    private var progress: Double { total > 0 ? Double(completed) / Double(total) : 0 }
    private var percent: Int { Int((progress * 100).rounded()) }

    private var errorMessage: String? {
        if case let .failed(msg) = snapshot.status, !finished { return msg }
        return nil
    }

    private var statusBadge: (String, Color, Color) {
        if finished { return ("已完成", CatTheme.successSoft, CatTheme.success) }
        switch snapshot.status {
        case .running: return ("下载中", CatTheme.accentSoft, CatTheme.accent)
        case .queued: return ("排队中", CatTheme.surfaceSecondary, CatTheme.inkSecondary)
        case .failed: return ("下载失败", CatTheme.destructiveSoft, CatTheme.destructive)
        case .paused, .idle: return ("已暂停", CatTheme.surfaceSecondary, CatTheme.inkSecondary)
        case .completed: return ("已完成", CatTheme.successSoft, CatTheme.success)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                CachedCoverView(urlString: gallery.cover, cornerRadius: 9, maxPixelSize: 220)
                    .frame(width: 56, height: 76)

                VStack(alignment: .leading, spacing: 6) {
                    Text(gallery.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CatTheme.inkPrimary)
                        .lineLimit(2)

                    HStack(spacing: 6) {
                        StatusPill(text: statusBadge.0, background: statusBadge.1, foreground: statusBadge.2)
                        let rate = snapshot.status == .running ? formatTransferRate(snapshot.bytesPerSec) : ""
                        Text(rate.isEmpty ? "\(completed)/\(total) 页 (\(percent)%)" : "\(completed)/\(total) 页 · \(rate)")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(CatTheme.inkSecondary)
                            .lineLimit(1)
                    }

                    ProgressView(value: progress)
                        .tint(finished ? CatTheme.success : (errorMessage != nil ? CatTheme.destructive : CatTheme.accent))
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Menu {
                    Button { onDetail() } label: {
                        Label("查看画廊详情", systemImage: "info.circle")
                    }
                    Button { onExport("cbz") } label: {
                        Label("导出 CBZ", systemImage: "doc.zipper")
                    }
                    .disabled(!finished || isExporting)
                    Button { onExport("zip") } label: {
                        Label("导出 ZIP", systemImage: "archivebox")
                    }
                    .disabled(!finished || isExporting)
                    Divider()
                    Button(role: .destructive) { onDelete() } label: {
                        Label("移除下载", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title3)
                        .foregroundStyle(CatTheme.inkSecondary)
                        .frame(width: 36, height: 36)
                }
                .accessibilityLabel("更多下载操作")
            }

            if let err = errorMessage {
                HStack(spacing: 8) {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(CatTheme.destructive)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Button("改下官方原包 →") {
                        onArchive()
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            HStack(spacing: 8) {
                Button {
                    onRead()
                } label: {
                    Label("阅读", systemImage: "book")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .disabled(completed <= 0)

                if !finished {
                    Button {
                        if snapshot.status.isActive { onPause() } else { onResume() }
                    } label: {
                        Image(systemName: snapshot.status.isActive ? "pause.fill" : "play.fill")
                            .frame(width: 24, height: 22)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel(snapshot.status.isActive ? "暂停下载" : "继续下载")
                }

                if isExporting {
                    ProgressView()
                        .controlSize(.small)
                }

                Spacer()

                Text(record.quality.label)
                    .font(.caption)
                    .foregroundStyle(CatTheme.inkSecondary)
            }
        }
        .padding(12)
        .background(CatTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(CatTheme.hairline, lineWidth: 0.5)
        )
    }
}

private struct ArchiveDownloadCardView: View {
    let item: ArchiveDownloadItem
    let fileURL: URL?
    let onShare: (URL) -> Void
    let onCancel: () -> Void
    let onDelete: () -> Void

    private var statusBadge: (String, Color, Color) {
        switch item.status {
        case .resolving: return ("解析中", CatTheme.accentSoft, CatTheme.accent)
        case .downloading: return ("后台下载中", CatTheme.accentSoft, CatTheme.accent)
        case .completed: return ("已保存", CatTheme.successSoft, CatTheme.success)
        case .failed: return ("已停止", CatTheme.destructiveSoft, CatTheme.destructive)
        }
    }

    private var errorText: String? {
        if case let .failed(msg) = item.status { return msg }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "doc.zipper")
                    .font(.title3)
                    .foregroundStyle(item.isOriginal ? CatTheme.accent : CatTheme.inkSecondary)
                    .frame(width: 38, height: 38)
                    .background(CatTheme.surfaceSecondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    Text(item.galleryTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CatTheme.inkPrimary)
                        .lineLimit(2)

                    HStack(spacing: 6) {
                        StatusPill(text: statusBadge.0, background: statusBadge.1, foreground: statusBadge.2)
                        Text(item.kindLabel)
                            .font(.caption)
                            .foregroundStyle(CatTheme.inkSecondary)
                        if item.totalBytes > 0 {
                            Text("\(formatBytes(item.bytesWritten)) / \(formatBytes(item.totalBytes))")
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(CatTheme.inkSecondary)
                                .lineLimit(1)
                        } else if !item.sizeHint.isEmpty {
                            Text(item.sizeHint)
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(CatTheme.inkSecondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                        .font(.subheadline)
                        .foregroundStyle(CatTheme.inkSecondary)
                        .frame(width: 32, height: 32)
                }
                .accessibilityLabel("移除归档记录")
            }

            if item.status.isActive {
                ProgressView(value: item.progress)
                    .tint(CatTheme.accent)
            }

            if let err = errorText {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(CatTheme.destructive)
                    .lineLimit(2)
            }

            HStack(spacing: 8) {
                if let url = fileURL {
                    Button {
                        onShare(url)
                    } label: {
                        Label("分享 / 保存", systemImage: "square.and.arrow.up")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                            .foregroundStyle(.white)
                            .background(CatTheme.accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                } else if item.status.isActive {
                    Button(role: .destructive, action: onCancel) {
                        Text("取消下载")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                            .foregroundStyle(CatTheme.destructive)
                            .background(CatTheme.destructiveSoft, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                if item.status == .completed {
                    Text("已存至「文件」App")
                        .font(.caption2)
                        .foregroundStyle(CatTheme.inkSecondary)
                }
            }
        }
        .padding(12)
        .background(CatTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(CatTheme.hairline, lineWidth: 0.5)
        )
    }
}

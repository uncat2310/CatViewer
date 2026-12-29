import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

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
                                        snapshot: appState.downloadManager.progressByKey[record.gallery.key]
                                            ?? DownloadProgressSnapshot(),
                                        isExporting: exportingKey == record.gallery.key,
                                        exportAvailable: exportingKey == nil,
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
        .alert(
            "移除离线下载？",
            isPresented: Binding(
                get: { deleteTarget != nil },
                set: { if !$0 { deleteTarget = nil } }
            ), presenting: deleteTarget
        ) { target in
            Button("取消", role: .cancel) {}
            Button("移除", role: .destructive) {
                appState.deleteDownload(target)
            }
        } message: { target in
            Text("将删除「\(target.gallery.title)」的本地离线图片文件。")
        }
        .shareFileSheet(url: $exportURL, detents: [.medium, .large])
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
    let exportAvailable: Bool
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
        if case .failed(let msg) = snapshot.status, !finished { return msg }
        return nil
    }

    private var statusBadge: (String, Color, Color) {
        if finished { return ("已完成", CatTheme.successSoft, CatTheme.success) }
        switch snapshot.status {
        case .running: return ("下载中", CatTheme.accentSoft, CatTheme.accent)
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
                        Text(
                            rate.isEmpty ? "\(completed)/\(total) 页 (\(percent)%)" : "\(completed)/\(total) 页 · \(rate)"
                        )
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(CatTheme.inkSecondary)
                        .lineLimit(1)
                    }

                    ProgressView(value: progress)
                        .tint(
                            finished ? CatTheme.success : (errorMessage != nil ? CatTheme.destructive : CatTheme.accent)
                        )
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Menu {
                    Button {
                        onDetail()
                    } label: {
                        Label("查看画廊详情", systemImage: "info.circle")
                    }
                    Button {
                        onExport("cbz")
                    } label: {
                        Label("导出 CBZ", systemImage: "doc.zipper")
                    }
                    .disabled(!finished || !exportAvailable)
                    Button {
                        onExport("zip")
                    } label: {
                        Label("导出 ZIP", systemImage: "archivebox")
                    }
                    .disabled(!finished || !exportAvailable)
                    Divider()
                    Button(role: .destructive) {
                        onDelete()
                    } label: {
                        Label("移除下载", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title3)
                        .foregroundStyle(CatTheme.inkSecondary)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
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

                    Button("官方归档", systemImage: "archivebox", action: onArchive)
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                }
            }

            HStack(spacing: 8) {
                Button("阅读", systemImage: "book", action: onRead)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(completed <= 0)

                if !finished {
                    Button(
                        snapshot.status.isActive ? "暂停下载" : "继续下载",
                        systemImage: snapshot.status.isActive ? "pause.fill" : "play.fill",
                        action: snapshot.status.isActive ? onPause : onResume
                    )
                    .labelStyle(.iconOnly)
                    .buttonStyle(.bordered)
                    .controlSize(.large)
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
        .catCard()
    }
}

// Use a file representation so the share sheet offers the ZIP itself, even for large archives.
private struct ArchiveFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .zip) { file in
            SentTransferredFile(file.url)
        }
    }
}

/// The offer in Details and the saved transfer in Downloads use the same actions and status.
struct ArchiveTransferRow: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @ScaledMetric(relativeTo: .subheadline) private var symbolSize: CGFloat = 18

    let item: ArchiveDownloadItem?
    let title: String
    let detail: String
    let onDownload: (() -> Void)?

    var body: some View {
        let fileURL = item.flatMap { appState.downloadManager.archiveFileURL(for: $0) }
        let layout =
            dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))

        VStack(alignment: .leading, spacing: 8) {
            layout {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline).foregroundStyle(CatTheme.inkPrimary)
                    status(saved: fileURL != nil)
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(CatTheme.inkSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)

                actions(fileURL: fileURL)
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.large)
                    .fixedSize()
            }

            if let item, item.status == .downloading, item.totalBytes > 0 {
                HStack(spacing: 8) {
                    ProgressView(value: item.progress)
                        .accessibilityLabel("\(title)下载进度")
                    Text(item.progress, format: .percent.precision(.fractionLength(0)))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(CatTheme.inkSecondary)
                        .fixedSize()
                        .accessibilityHidden(true)
                }
            }
            if let failure {
                Text(failure)
                    .font(.footnote)
                    .foregroundStyle(CatTheme.destructive)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var failure: String? {
        guard let item, case .failed(let message) = item.status, !item.status.isCancelled else { return nil }
        return message
    }

    @ViewBuilder
    private func status(saved: Bool) -> some View {
        if let item, saved {
            let savedLabel = Label("已保存", systemImage: "checkmark.circle.fill")
                .foregroundStyle(CatTheme.success)
            if item.sizeHint.isEmpty {
                savedLabel
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        savedLabel
                        Text(item.sizeHint)
                    }
                    .fixedSize()
                    VStack(alignment: .leading, spacing: 4) {
                        savedLabel
                        Text(item.sizeHint)
                    }
                }
            }
        } else if let item, item.status.isActive {
            if item.totalBytes > 0 {
                Text("\(formatBytes(item.bytesWritten)) / \(formatBytes(item.totalBytes))")
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                    Text(item.status == .resolving ? "正在准备下载…" : "下载中 · \(formatBytes(item.bytesWritten))")
                }
            }
        } else if item?.status.isCancelled == true && onDownload == nil {
            Text(detail.isEmpty ? "已取消" : "已取消 · \(detail)")
        } else if !detail.isEmpty {
            Text(detail)
        }
    }

    @ViewBuilder
    private func actions(fileURL: URL?) -> some View {
        if let fileURL {
            ShareLink(item: ArchiveFile(url: fileURL), preview: SharePreview(fileURL.lastPathComponent)) {
                actionLabel("分享", symbol: "square.and.arrow.up")
            }
            .accessibilityLabel("分享或保存\(title)")
        } else if let item, item.status.isActive {
            Button(role: .destructive) {
                appState.downloadManager.cancelArchiveDownload(id: item.id)
            } label: {
                actionLabel("取消", symbol: "xmark")
            }
            .tint(CatTheme.inkSecondary)
            .accessibilityLabel("取消下载\(title)")
        } else if let onDownload {
            Button(action: onDownload) {
                actionLabel(failure == nil ? "下载" : "重试", symbol: failure == nil ? "arrow.down" : "arrow.clockwise")
            }
            .accessibilityLabel(failure == nil ? "下载\(title)" : "重新下载\(title)")
        }
    }

    private func actionLabel(_ text: String, symbol: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .frame(width: symbolSize, height: symbolSize)
                .accessibilityHidden(true)
            Text(text)
        }
        .font(.subheadline.weight(.semibold))
        .frame(minWidth: 60)
    }
}

private struct ArchiveDownloadCardView: View {
    let item: ArchiveDownloadItem
    let onDelete: () -> Void
    @State private var confirmRemoval = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: "doc.zipper")
                    .font(.title3)
                    .foregroundStyle(CatTheme.accent)
                    .accessibilityHidden(true)
                Text(item.galleryTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CatTheme.inkPrimary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    confirmRemoval = true
                } label: {
                    Label("移除归档", systemImage: "trash")
                        .labelStyle(.iconOnly)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .tint(CatTheme.inkSecondary)
                .alert("移除\(item.kindLabel)？", isPresented: $confirmRemoval) {
                    Button("取消", role: .cancel) {}
                    Button("移除", role: .destructive, action: onDelete)
                } message: {
                    Text("将删除「\(item.galleryTitle)」的本机归档文件和下载记录。如果仍在下载，任务也会停止。")
                }
            }

            ArchiveTransferRow(item: item, title: item.kindLabel, detail: item.sizeHint, onDownload: nil)
        }
        .padding(12)
        .catCard()
    }
}

import SwiftUI

struct ArchiveSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let gallery: Gallery
    let archiveURL: URL

    @State private var state: LoadState<ArchiveOptions> = LoadState(busy: true)
    @State private var actionError: String? = nil
    @State private var shareFileURL: URL? = nil

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text(gallery.title)
                            .font(.caption)
                            .foregroundStyle(CatTheme.inkSecondary)
                            .lineLimit(1)
                        Spacer()
                        if let bal = state.value?.balance, !bal.isEmpty {
                            StatusPill(
                                text: bal.replacingOccurrences(of: "Current funds:", with: "").trimmingCharacters(in: .whitespaces),
                                background: CatTheme.surfaceSecondary,
                                foreground: CatTheme.inkPrimary
                            )
                        }
                    }

                    if let actionError {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(CatTheme.destructive)
                            Text(actionError)
                                .font(.caption)
                                .foregroundStyle(CatTheme.destructive)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(10)
                        .background(CatTheme.destructiveSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    if state.busy {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("正在查询归档费用与大小…")
                                .font(.subheadline)
                                .foregroundStyle(CatTheme.inkSecondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 28)
                    } else if let err = state.error {
                        Text(err)
                            .font(.subheadline)
                            .foregroundStyle(CatTheme.destructive)
                    } else if let options = state.value {
                        VStack(spacing: 0) {
                            ForEach(Array(options.options.enumerated()), id: \.element.id) { idx, option in
                                let isOrg = option.type == "org"
                                let isFree = option.cost.localizedCaseInsensitiveContains("free")
                                let task = appState.downloadManager.archiveItem(galleryKey: gallery.key, optionType: option.type)
                                let completedFile = task.flatMap { appState.downloadManager.archiveFileURL(for: $0) }

                                VStack(spacing: 10) {
                                    HStack(spacing: 12) {
                                        VStack(alignment: .leading, spacing: 5) {
                                            Text(isOrg ? "原图归档 (Original)" : "重采样归档 (Resample)")
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(CatTheme.inkPrimary)
                                            HStack(spacing: 8) {
                                                if !option.size.isEmpty {
                                                    Text(option.size)
                                                        .font(.caption)
                                                        .monospacedDigit()
                                                        .foregroundStyle(CatTheme.inkSecondary)
                                                }
                                                StatusPill(
                                                    text: isFree ? "免费" : option.cost,
                                                    background: isFree ? CatTheme.successSoft : CatTheme.accentSoft,
                                                    foreground: isFree ? CatTheme.success : CatTheme.accent
                                                )
                                            }
                                        }

                                        Spacer(minLength: 8)

                                        // Unified fixed-size action pills so both options align cleanly
                                        if let task, task.status.isActive {
                                            let pct = Int((task.progress * 100).rounded())
                                            HStack(spacing: 6) {
                                                ProgressView()
                                                    .controlSize(.mini)
                                                Text(task.status == .resolving ? "解析中" : "\(pct)%")
                                                    .font(.caption.weight(.semibold))
                                                    .monospacedDigit()
                                                    .foregroundStyle(CatTheme.accent)
                                            }
                                            .frame(width: 96, height: 34)
                                            .background(CatTheme.accentSoft, in: Capsule())
                                        } else if let fileURL = completedFile {
                                            Button {
                                                shareFileURL = fileURL
                                            } label: {
                                                Label("分享保存", systemImage: "square.and.arrow.up")
                                                    .font(.caption.weight(.semibold))
                                                    .frame(width: 96, height: 34)
                                                    .foregroundStyle(CatTheme.success)
                                                    .background(CatTheme.successSoft, in: Capsule())
                                            }
                                            .buttonStyle(.plain)
                                        } else {
                                            Button {
                                                startBackgroundDownload(options: options, option: option)
                                            } label: {
                                                Text(isOrg ? "下载原包" : "下载重采样")
                                                    .font(.subheadline.weight(.semibold))
                                                    .frame(width: 96, height: 34)
                                                    .foregroundStyle(isOrg ? .white : CatTheme.accent)
                                                    .background(isOrg ? CatTheme.accent : CatTheme.accentSoft, in: Capsule())
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }

                                    if let task, task.status == .downloading {
                                        VStack(alignment: .leading, spacing: 4) {
                                            ProgressView(value: task.progress)
                                                .tint(CatTheme.accent)
                                            HStack {
                                                let written = formatBytes(task.bytesWritten)
                                                let totalStr = task.totalBytes > 0 ? formatBytes(task.totalBytes) : option.size
                                                Text("后台静默下载中 · \(written) / \(totalStr)")
                                                    .font(.caption2)
                                                    .monospacedDigit()
                                                    .foregroundStyle(CatTheme.inkSecondary)
                                                Spacer()
                                                Button("取消", role: .destructive) {
                                                    appState.downloadManager.cancelArchiveDownload(id: task.id)
                                                }
                                                .font(.caption2.weight(.semibold))
                                            }
                                        }
                                    }
                                }
                                .padding(14)

                                if idx < options.options.count - 1 {
                                    Divider().padding(.leading, 14)
                                }
                            }
                        }
                        .background(CatTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(CatTheme.hairline, lineWidth: 0.5)
                        )

                        Text("支持系统级后台静默下载：发起后可直接关闭本页、切换应用或锁屏。完成后自动保存至「文件」App → 我的 iPhone → CatViewer → Archives，并可在「下载」页随时分享。")
                            .font(.caption)
                            .foregroundStyle(CatTheme.inkSecondary)
                    }
                }
                .padding(16)
            }
            .background(CatTheme.canvas)
            .navigationTitle("官方归档下载")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .task {
            state = LoadState(busy: true)
            do {
                let opts = try await appState.repository.archiveOptions(url: archiveURL, session: appState.session)
                state = LoadState(value: opts)
            } catch {
                state = LoadState(error: error.userMessage)
            }
        }
        .sheet(isPresented: Binding(
            get: { shareFileURL != nil },
            set: { if !$0 { shareFileURL = nil } }
        )) {
            if let fileURL = shareFileURL {
                ShareSheet(items: [fileURL])
            }
        }
    }

    private func startBackgroundDownload(options: ArchiveOptions, option: ArchiveOption) {
        actionError = nil
        Task {
            do {
                try await appState.downloadManager.startBackgroundArchiveDownload(
                    gallery: gallery,
                    optionsURL: options.url,
                    option: option
                )
            } catch {
                actionError = error.userMessage
            }
        }
    }
}

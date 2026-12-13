import SwiftUI

struct ArchiveSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let gallery: Gallery
    let archiveURL: URL

    @State private var state: LoadState<ArchiveOptions> = LoadState(busy: true)
    @State private var actionError: String?
    @State private var pendingDownload: ArchiveOption?

    var body: some View {
        NavigationStack {
            Group {
                if state.busy {
                    ProgressView("正在查询归档费用与大小…")
                } else if let error = state.error {
                    ContentUnavailableView {
                        Label("无法读取归档", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(error)
                    } actions: {
                        Button("重试") { Task { await loadOptions() } }
                            .buttonStyle(.bordered)
                    }
                } else if let options = state.value {
                    archiveList(options)
                }
            }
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
        .task(id: appState.session) { await loadOptions() }
    }

    private func archiveList(_ options: ArchiveOptions) -> some View {
        List {
            Section {
                Text(gallery.title).font(.headline)
                if !options.balance.isEmpty {
                    LabeledContent(
                        "账户余额",
                        value: options.balance
                            .replacingOccurrences(of: "Current funds:", with: "", options: .caseInsensitive)
                            .trimmingCharacters(in: .whitespaces)
                    )
                    .monospacedDigit()
                }
            }

            Section {
                if let actionError {
                    Label(actionError, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(CatTheme.destructive)
                }
                ForEach(options.options) { option in
                    archiveRow(option, in: options)
                }
            } footer: {
                Text("开始下载后可以关闭此页、切换应用或锁屏。归档会自动保存到「文件」App 的本机存储 → CatViewer → Archives，也可在「下载」页分享。")
            }
        }
        .listStyle(.insetGrouped)
        .alert(
            "确认下载归档？",
            isPresented: Binding(
                get: { pendingDownload != nil },
                set: { if !$0 { pendingDownload = nil } }
            ), presenting: pendingDownload
        ) { option in
            Button("取消", role: .cancel) {}
            Button("确认下载") { startBackgroundDownload(options: options, option: option) }
        } message: { option in
            Text("「\(gallery.title)」的\(option.type == "org" ? "原图归档" : "重采样归档") · \(option.cost)。提交后取消下载可能仍会产生费用。")
        }
    }

    private func archiveRow(_ option: ArchiveOption, in options: ArchiveOptions) -> some View {
        let task = appState.downloadManager.archiveItem(galleryKey: gallery.key, optionType: option.type)
        let free =
            option.cost.trimmingCharacters(in: .punctuationCharacters.union(.whitespacesAndNewlines))
            .caseInsensitiveCompare("free") == .orderedSame
        let layout =
            dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 12))

        return VStack(alignment: .leading, spacing: 10) {
            layout {
                VStack(alignment: .leading, spacing: 4) {
                    Text(option.type == "org" ? "原图归档 (Original)" : "重采样归档 (Resample)")
                        .font(.headline)
                    Text([option.size, free ? "免费" : option.cost].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if let task, task.status.isActive {
                    Button("取消下载", role: .destructive) {
                        appState.downloadManager.cancelArchiveDownload(id: task.id)
                    }
                    .buttonStyle(.bordered)
                } else if let task, let url = appState.downloadManager.archiveFileURL(for: task) {
                    ArchiveShareLink(url: url)
                } else {
                    Button("下载", systemImage: "arrow.down.circle") {
                        if free {
                            startBackgroundDownload(options: options, option: option)
                        } else {
                            pendingDownload = option
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityLabel(option.type == "org" ? "下载原图归档" : "下载重采样归档")
                }
            }
            .controlSize(.large)

            if let task, task.status.isActive {
                if task.totalBytes > 0 {
                    ProgressView(value: task.progress) {
                        Text("\(formatBytes(task.bytesWritten)) / \(formatBytes(task.totalBytes))")
                    } currentValueLabel: {
                        Text(task.progress, format: .percent.precision(.fractionLength(0)))
                    }
                    .monospacedDigit()
                } else {
                    HStack {
                        ProgressView()
                        Text(task.status == .resolving ? "正在获取下载地址…" : "后台下载中 · \(formatBytes(task.bytesWritten))")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func loadOptions() async {
        pendingDownload = nil
        actionError = nil
        state = LoadState(busy: true)
        do {
            let options = try await appState.repository.archiveOptions(url: archiveURL, session: appState.session)
            guard !Task.isCancelled else { return }
            state = LoadState(value: options)
        } catch {
            guard !Task.isCancelled else { return }
            state = LoadState(error: error.userMessage)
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

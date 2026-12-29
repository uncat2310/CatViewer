import SwiftUI

struct ArchiveSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @ScaledMetric(relativeTo: .body) private var compactHeight: CGFloat = 352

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
        .presentationBackground(CatTheme.canvas)
        .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.height(compactHeight), .large])
        .presentationDragIndicator(.visible)
        .task(id: appState.session) { await loadOptions() }
    }

    private func archiveList(_ options: ArchiveOptions) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(gallery.title)
                        .font(.headline)
                        .foregroundStyle(CatTheme.inkPrimary)
                    if !options.balance.isEmpty {
                        let balance = options.balance
                            .replacingOccurrences(of: "Current funds:", with: "", options: .caseInsensitive)
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        Text("账户余额  \(balance)")
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(CatTheme.inkSecondary)
                    }
                }

                VStack(spacing: 0) {
                    ForEach(options.options) { option in
                        if option.id != options.options.first?.id { Divider() }
                        ArchiveTransferRow(
                            item: appState.downloadManager.archiveItem(
                                galleryKey: gallery.key, optionType: option.type),
                            title: option.kindLabel,
                            detail: option.offer(stacked: dynamicTypeSize.isAccessibilitySize)
                        ) {
                            if option.isFree {
                                startBackgroundDownload(options: options, option: option)
                            } else {
                                pendingDownload = option
                            }
                        }
                        .padding(.vertical, 14)
                    }
                }
                .padding(.horizontal, 16)
                .catCard(cornerRadius: 16)

                if let actionError {
                    Label(actionError, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(CatTheme.destructive)
                }

                Text("支持后台下载，完成后可在「下载」页分享。\n保存位置为「文件」中的 CatViewer → Archives。")
                    .font(.footnote)
                    .foregroundStyle(CatTheme.inkSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
        .scrollBounceBehavior(.basedOnSize)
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
            Text("\(option.kindLabel) · \(option.cost)\n「\(gallery.title)」\n确认后即使取消下载，也可能产生费用。")
        }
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
                // A transfer error is already shown in its row. Preflight errors have no transfer.
                let item = appState.downloadManager.archiveItem(galleryKey: gallery.key, optionType: option.type)
                if item?.status != .failed(error.userMessage) { actionError = error.userMessage }
            }
        }
    }
}

extension ArchiveOption {
    var kindLabel: String { type == "org" ? "原图归档" : "重采样归档" }

    var isFree: Bool {
        cost.trimmingCharacters(in: .punctuationCharacters.union(.whitespacesAndNewlines))
            .caseInsensitiveCompare("free") == .orderedSame
    }

    func offer(stacked: Bool = false) -> String {
        [size, isFree ? "免费" : cost]
            .filter { !$0.isEmpty }
            .joined(separator: stacked ? "\n" : " · ")
    }
}

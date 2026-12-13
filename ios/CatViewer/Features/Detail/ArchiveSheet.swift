import SwiftUI

struct ArchiveSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let gallery: Gallery
    let archiveURL: URL

    @State private var state: LoadState<ArchiveOptions> = LoadState(busy: true)
    @State private var downloadingType: String? = nil
    @State private var downloadedFileURL: URL? = nil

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
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(isOrg ? "原图归档 (Original)" : "重采样归档 (Resample)")
                                            .font(.subheadline.weight(.semibold))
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
                                    Spacer()
                                    if downloadingType == option.type {
                                        ProgressView()
                                    } else if isOrg {
                                        Button("下载原包") { startDownload(options: options, option: option) }
                                            .buttonStyle(.borderedProminent)
                                            .disabled(downloadingType != nil)
                                    } else {
                                        Button("下载重采样") { startDownload(options: options, option: option) }
                                            .buttonStyle(.bordered)
                                            .disabled(downloadingType != nil)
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

                        Text("下载完成后将弹出系统分享面板，可保存到「文件」App 或直接发送到其他阅读器。")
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
            get: { downloadedFileURL != nil },
            set: { if !$0 { downloadedFileURL = nil } }
        )) {
            if let fileURL = downloadedFileURL {
                ShareSheet(items: [fileURL])
            }
        }
    }

    private func startDownload(options: ArchiveOptions, option: ArchiveOption) {
        guard downloadingType == nil else { return }
        downloadingType = option.type
        Task {
            defer { downloadingType = nil }
            do {
                let tempURL = try await appState.repository.downloadArchiveToTemp(
                    optionsURL: options.url,
                    option: option,
                    galleryTitle: gallery.title,
                    session: appState.session
                )
                downloadedFileURL = tempURL
            } catch {
                appState.showToast(error.userMessage)
            }
        }
    }
}

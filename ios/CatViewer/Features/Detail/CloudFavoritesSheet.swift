import SwiftUI

struct CloudFavoritesSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let gallery: Gallery

    @State private var state: LoadState<FavoriteOptions> = LoadState(busy: true)
    @State private var selectedSlot: Int = 0
    @State private var note: String = ""
    @State private var showNoteEditor: Bool = false
    @State private var saving: Bool = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(gallery.title)
                        .font(.caption)
                        .foregroundStyle(CatTheme.inkSecondary)
                        .lineLimit(1)

                    if state.busy {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("正在加载云端收藏夹…")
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
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                            ForEach(options.folders) { folder in
                                let active = selectedSlot == folder.slot
                                Button {
                                    selectedSlot = folder.slot
                                } label: {
                                    HStack(spacing: 7) {
                                        CategoryDot(color: CatTheme.favoriteSlotColor(folder.slot), size: 8)
                                        Text(folder.label)
                                            .font(.subheadline.weight(active ? .semibold : .regular))
                                            .foregroundStyle(active ? CatTheme.accent : CatTheme.inkPrimary)
                                            .lineLimit(1)
                                        Spacer(minLength: 2)
                                        if active {
                                            Image(systemName: "checkmark")
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(CatTheme.accent)
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .frame(height: 44)
                                    .background(
                                        active ? CatTheme.accentSoft : CatTheme.surface,
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .strokeBorder(active ? CatTheme.accent : CatTheme.hairline, lineWidth: active ? 1.2 : 0.5)
                                    )
                                }
                                .buttonStyle(.plain)
                                .sensoryFeedback(.selection, trigger: active)
                            }
                        }

                        if showNoteEditor {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("备注（最多 200 字）")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(CatTheme.inkSecondary)
                                TextField("输入收藏备注…", text: $note, axis: .vertical)
                                    .lineLimit(2...4)
                                    .padding(10)
                                    .background(CatTheme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .strokeBorder(CatTheme.hairline, lineWidth: 0.5)
                                    )
                                    .onChange(of: note) { _, next in
                                        if next.count > 200 { note = String(next.prefix(200)) }
                                    }
                                Text("\(note.count) / 200")
                                    .font(.caption2)
                                    .monospacedDigit()
                                    .foregroundStyle(CatTheme.inkSecondary)
                                    .frame(maxWidth: .infinity, alignment: .trailing)
                            }
                        } else {
                            Button {
                                showNoteEditor = true
                            } label: {
                                HStack {
                                    Text("添加备注（可选）")
                                        .font(.subheadline)
                                        .foregroundStyle(CatTheme.inkSecondary)
                                    Spacer()
                                    Image(systemName: "chevron.down")
                                        .font(.caption)
                                        .foregroundStyle(CatTheme.inkSecondary)
                                }
                                .padding(.vertical, 6)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(16)
            }
            .background(CatTheme.canvas)
            .safeAreaInset(edge: .bottom) {
                if let options = state.value {
                    VStack(spacing: 0) {
                        Divider()
                        HStack(spacing: 10) {
                            if options.selected != nil {
                                Button(role: .destructive) {
                                    submit(slot: nil, note: "")
                                } label: {
                                    Text("移出云端")
                                        .font(.subheadline.weight(.semibold))
                                        .frame(height: 44)
                                        .padding(.horizontal, 10)
                                }
                                .buttonStyle(.bordered)
                                .disabled(saving)
                            }
                            Button {
                                submit(slot: selectedSlot, note: note)
                            } label: {
                                if saving {
                                    ProgressView()
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 44)
                                } else {
                                    Text(options.selected != nil ? "更新云端收藏" : "保存至云端收藏")
                                        .font(.subheadline.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 44)
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(saving)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(CatTheme.surface)
                    }
                }
            }
            .navigationTitle("云端收藏")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .task {
            await loadOptions()
        }
    }

    private func loadOptions() async {
        state = LoadState(busy: true)
        do {
            let opts = try await appState.repository.favoriteOptions(gallery: gallery, session: appState.session)
            state = LoadState(value: opts)
            selectedSlot = opts.selected ?? 0
            note = opts.note
            showNoteEditor = !opts.note.isEmpty
        } catch {
            state = LoadState(error: error.userMessage)
        }
    }

    private func submit(slot: Int?, note: String) {
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                try await appState.repository.updateFavorite(gallery: gallery, slot: slot, note: note, session: appState.session)
                appState.invalidateCloudCatalog()
                appState.showToast(slot == nil ? "已移出云端收藏" : "云端收藏已保存")
                dismiss()
            } catch {
                appState.showToast(error.userMessage)
            }
        }
    }
}

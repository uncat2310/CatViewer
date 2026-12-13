import SwiftUI

struct CloudFavoritesSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let gallery: Gallery
    var onFavoriteChanged: ((Bool) -> Void)? = nil

    @State private var state: LoadState<FavoriteOptions> = LoadState(busy: true)
    @State private var selectedSlot: Int = 0
    @State private var note: String = ""
    @State private var showNoteEditor: Bool = false
    @State private var pendingRemoval: Gallery?
    @State private var saving: Bool = false
    @State private var saveError: String?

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
                                    .catCard(cornerRadius: 10)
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
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(16)
            }
            .disabled(saving)
            .background(CatTheme.canvas)
            .safeAreaInset(edge: .bottom) {
                if let options = state.value {
                    VStack(spacing: 0) {
                        Divider()
                        HStack(spacing: 10) {
                            if options.selected != nil {
                                Button(role: .destructive) {
                                    pendingRemoval = gallery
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
        .confirmCloudRemoval($pendingRemoval) { _ in submit(slot: nil, note: "") }
        .alert(
            "云端收藏",
            isPresented: Binding(
                get: { saveError != nil },
                set: { if !$0 { saveError = nil } }
            )
        ) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(saveError ?? "")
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
            let session = appState.session
            let opts = try await appState.repository.favoriteOptions(gallery: gallery, session: session)
            guard appState.session == session, !Task.isCancelled else { return }
            onFavoriteChanged?(opts.selected != nil)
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
        let session = appState.session
        Task {
            defer { saving = false }
            do {
                try await appState.repository.updateFavorite(gallery: gallery, slot: slot, note: note, session: session)
                guard appState.session == session else { return }
                onFavoriteChanged?(slot != nil)
                appState.invalidateCloudCatalog()
                appState.showToast(slot == nil ? "已移出云端收藏" : "云端收藏已保存")
                dismiss()
            } catch {
                saveError = error.userMessage
            }
        }
    }
}

extension View {
    func confirmCloudRemoval(_ pending: Binding<Gallery?>, perform: @escaping (Gallery) -> Void) -> some View {
        let presented = Binding(get: { pending.wrappedValue != nil }, set: { if !$0 { pending.wrappedValue = nil } })
        return alert("移出云端收藏？", isPresented: presented, presenting: pending.wrappedValue) { item in
            Button("移出", role: .destructive) { perform(item) }
            Button("取消", role: .cancel) {}
        } message: { item in
            Text("《\(item.title)》的云端收藏和备注将从所有设备移除。本地收藏和下载不受影响。")
        }
    }
}

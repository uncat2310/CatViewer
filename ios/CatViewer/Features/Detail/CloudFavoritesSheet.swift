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
            Group {
                if state.busy {
                    ProgressView("正在加载云端收藏夹…")
                } else if let error = state.error {
                    ContentUnavailableView {
                        Label("未能读取收藏夹", systemImage: "exclamationmark.icloud")
                    } description: {
                        Text(error)
                    } actions: {
                        Button("重试") { Task { await loadOptions() } }
                            .buttonStyle(.borderedProminent)
                    }
                } else if let options = state.value {
                    Form {
                        Section {
                            Picker("收藏夹", selection: $selectedSlot) {
                                ForEach(CloudFolderOrder(member: appState.session.member).ordered(options.folders)) {
                                    folder in
                                    HStack {
                                        CategoryDot(color: CatTheme.favoriteSlotColor(folder.slot), size: 9)
                                        Text(folder.displayName)
                                    }
                                    .tag(folder.slot)
                                }
                            }
                            .pickerStyle(.inline)
                        } header: {
                            Text(gallery.title)
                                .textCase(nil)
                                .lineLimit(2)
                        }

                        Section {
                            DisclosureGroup("收藏备注", isExpanded: $showNoteEditor) {
                                TextField("添加备注", text: $note, axis: .vertical)
                                    .lineLimit(2...6)
                                    .onChange(of: note) { _, next in
                                        if next.count > 200 { note = String(next.prefix(200)) }
                                    }
                            }
                        } footer: {
                            if showNoteEditor {
                                Text("\(note.count) / 200").monospacedDigit()
                            }
                        }

                        if options.selected != nil {
                            Button("移出云端收藏", role: .destructive) { pendingRemoval = gallery }
                        }
                    }
                    .disabled(saving)
                }
            }
            .navigationTitle("云端收藏")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView().accessibilityLabel("正在保存")
                    } else if let options = state.value {
                        Button("保存") { submit(slot: selectedSlot, note: note) }
                            .disabled(!options.folders.contains { $0.slot == selectedSlot })
                    }
                }
            }
        }
        .interactiveDismissDisabled(saving)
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
        .task(id: appState.session) {
            await loadOptions()
        }
    }

    private func loadOptions() async {
        state = LoadState(busy: true)
        let session = appState.session
        do {
            let opts = try await appState.repository.favoriteOptions(gallery: gallery, session: session)
            guard appState.session == session, !Task.isCancelled else { return }
            onFavoriteChanged?(opts.selected != nil)
            state = LoadState(value: opts)
            selectedSlot = opts.selected ?? opts.folders.first?.slot ?? 0
            note = opts.note
            showNoteEditor = !opts.note.isEmpty
        } catch {
            guard appState.session == session, !Task.isCancelled else { return }
            state = LoadState(error: error.userMessage)
        }
    }

    private func submit(slot: Int?, note: String) {
        guard !saving else { return }
        saving = true
        let session = appState.session
        let previousSlot = state.value?.selected
        Task {
            defer { saving = false }
            do {
                try await appState.repository.updateFavorite(gallery: gallery, slot: slot, note: note, session: session)
                guard appState.session == session else { return }
                onFavoriteChanged?(slot != nil)
                appState.cloudFavoriteConfirmed(gallery, previousSlot: previousSlot, slot: slot)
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

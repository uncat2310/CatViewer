import SwiftUI

struct FilterSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    let initialQuery: String
    let switchesToLatest: Bool
    let onApply: (Int, String) -> Void

    @State private var excludeMask: Int
    @State private var selectedLanguage: String?

    init(
        initialMask: Int,
        initialQuery: String,
        switchesToLatest: Bool,
        onApply: @escaping (Int, String) -> Void
    ) {
        self.initialQuery = initialQuery
        self.switchesToLatest = switchesToLatest
        self.onApply = onApply
        _excludeMask = State(initialValue: initialMask)
        _selectedLanguage = State(initialValue: extractLanguageToken(from: initialQuery))
    }

    private var current: SavedSearch {
        let query = selectedLanguage == extractLanguageToken(from: initialQuery)
            ? initialQuery : applyLanguageToken(to: initialQuery, language: selectedLanguage)
        return SavedSearch(query, excludeMask)
    }

    private func apply(_ item: SavedSearch) {
        onApply(item.exclude, item.query)
        dismiss()
    }

    private var includedCount: Int {
        GalleryCategory.all.filter { (excludeMask & $0.mask) == 0 }.count
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("语言", selection: $selectedLanguage) {
                        ForEach(QuickLanguage.all) { language in
                            Text(language.label).tag(language.token)
                        }
                    }
                    .catalogPickerStyle(accessible: typeSize.isAccessibilitySize)
                } footer: {
                    if switchesToLatest {
                        Text("应用后会切换到「最新」列表。")
                    }
                }

                Section {
                    Menu {
                        Button("常用漫画", systemImage: "books.vertical") {
                            excludeMask = GalleryCategory.mangaPresetExcludeMask
                        }
                        Button("反选分类", systemImage: "arrow.left.arrow.right") {
                            excludeMask ^= GalleryCategory.allMask
                        }
                        Divider()
                        Button("重置语言和分类", systemImage: "arrow.counterclockwise") {
                            excludeMask = 0
                            selectedLanguage = nil
                        }
                    } label: {
                        Label("快速选择", systemImage: "checklist")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }

                    ForEach(GalleryCategory.all) { category in
                        Toggle(
                            isOn: Binding(
                                get: { excludeMask & category.mask == 0 },
                                set: { included in
                                    if included { excludeMask &= ~category.mask } else { excludeMask |= category.mask }
                            }
                            )
                        ) {
                            HStack {
                                CategoryDot(color: CatTheme.categoryColor(category.name), size: 9)
                                Text(category.label)
                            }
                        }
                    }
                } header: {
                    Text("显示的分类（\(includedCount) / \(GalleryCategory.all.count)）")
                        .monospacedDigit()
                }
            }
            .navigationTitle("筛选画廊")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("应用") {
                        apply(current)
                    }
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
}

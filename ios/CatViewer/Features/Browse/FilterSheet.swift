import SwiftUI

struct FilterSheet: View {
    @Environment(\.dismiss) private var dismiss

    let initialMask: Int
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
        self.initialMask = initialMask
        self.initialQuery = initialQuery
        self.switchesToLatest = switchesToLatest
        self.onApply = onApply
        _excludeMask = State(initialValue: initialMask)
        _selectedLanguage = State(initialValue: extractLanguageToken(from: initialQuery))
    }

    private var includedCount: Int {
        GalleryCategory.all.filter { (excludeMask & $0.mask) == 0 }.count
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if switchesToLatest {
                        Label("应用筛选后将自动切换至「最新」列表。", systemImage: "info.circle")
                            .font(.footnote)
                            .foregroundStyle(CatTheme.accent)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(CatTheme.accentSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    // Quick Language Filter
                    VStack(alignment: .leading, spacing: 8) {
                        Text("语言快捷筛选")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(CatTheme.inkSecondary)

                        Picker("语言筛选", selection: $selectedLanguage) {
                            ForEach(QuickLanguage.all) { lang in
                                Text(lang.label).tag(lang.token)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    // 5x2 Category Grid
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("内容分类（已包含 \(includedCount) / \(GalleryCategory.all.count)）")
                                .font(.footnote.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(CatTheme.inkSecondary)
                            Spacer()
                            Button("重置") {
                                excludeMask = 0
                                selectedLanguage = nil
                            }
                            .font(.footnote.weight(.medium))
                            Button("常用漫画") {
                                excludeMask = GalleryCategory.mangaPresetExcludeMask
                            }
                            .font(.footnote.weight(.medium))
                            Button("反选") {
                                excludeMask ^= GalleryCategory.allMask
                            }
                            .font(.footnote.weight(.medium))
                        }

                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                            ForEach(GalleryCategory.all) { category in
                                let included = (excludeMask & category.mask) == 0
                                let dotColor = CatTheme.categoryColor(category.name)

                                Button {
                                    excludeMask ^= category.mask
                                } label: {
                                    HStack(spacing: 8) {
                                        CategoryDot(color: included ? dotColor : dotColor.opacity(0.28), size: 8)
                                        Text(category.label)
                                            .font(.subheadline.weight(included ? .semibold : .regular))
                                            .foregroundStyle(included ? CatTheme.inkPrimary : CatTheme.inkSecondary.opacity(0.55))
                                            .lineLimit(1)
                                        Spacer(minLength: 2)
                                        Image(systemName: included ? "checkmark.circle.fill" : "circle")
                                            .font(.body)
                                            .foregroundStyle(included ? CatTheme.accent : CatTheme.inkSecondary.opacity(0.35))
                                    }
                                    .padding(.horizontal, 12)
                                    .frame(height: 44)
                                    .background(
                                        included ? CatTheme.surface : CatTheme.surfaceSecondary,
                                        in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            .strokeBorder(
                                                included ? CatTheme.accent.opacity(0.45) : CatTheme.hairline,
                                                lineWidth: included ? 1 : 0.5
                                            )
                                    )
                                }
                                .buttonStyle(.plain)
                                .sensoryFeedback(.selection, trigger: included)
                                .accessibilityAddTraits(included ? .isSelected : [])
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(CatTheme.canvas)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 0) {
                    Divider()
                    Button {
                        let nextQuery = applyLanguageToken(to: initialQuery, language: selectedLanguage)
                        onApply(excludeMask, nextQuery)
                        dismiss()
                    } label: {
                        Text("应用筛选")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(CatTheme.surface)
                }
            }
            .navigationTitle("筛选画廊")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
}

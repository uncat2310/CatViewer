import SwiftUI
import UIKit

struct ReaderSettingsSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.dismiss) private var dismiss

    let isOffline: Bool
    let currentPage: Int
    let currentMedia: PageMedia?
    let onReloadPage: () -> Void
    let onSaveToPhotos: (UIImage) -> Void
    let onShareFile: (URL) -> Void

    private var prefs: Preferences { appState.preferences }

    var body: some View {
        NavigationStack {
            List {
                Section("阅读方向与布局") {
                    Picker("阅读模式", selection: appState.preferenceBinding(\.mode)) {
                        ForEach(ReadingMode.allCases) { m in
                            Text(m.shortLabel).tag(m)
                        }
                    }
                    .catalogPickerStyle(accessible: typeSize.isAccessibilitySize)

                    if prefs.mode != .scroll {
                        Picker("翻页效果", selection: appState.preferenceBinding(\.pageTurn)) {
                            ForEach(PageTurnStyle.allCases) { style in
                                Text(style.label).tag(style)
                            }
                        }
                        .catalogPickerStyle(accessible: typeSize.isAccessibilitySize)

                        Picker("画面适配", selection: appState.preferenceBinding(\.fit)) {
                            ForEach(FitMode.allCases) { f in
                                Text(f.label).tag(f)
                            }
                        }
                        .catalogPickerStyle(accessible: typeSize.isAccessibilitySize)
                    }
                }

                Section {
                    Picker("图片质量", selection: appState.preferenceBinding(\.quality)) {
                        ForEach(PictureQuality.allCases) { q in
                            Text(q.label).tag(q)
                        }
                    }
                    .catalogPickerStyle(accessible: typeSize.isAccessibilitySize)
                } header: {
                    Text("图片质量")
                } footer: {
                    Text(prefs.quality.subtitle)
                }

                Section("操控与显示") {
                    if prefs.mode != .scroll {
                        Toggle("轻点左右边缘翻页", isOn: appState.preferenceBinding(\.tapZoneFlip))
                    }
                    Toggle("隐藏控制栏时显示页码", isOn: appState.preferenceBinding(\.showReaderStatus))
                }

                Section("当前页操作（第 \(currentPage) 页）") {
                    if !isOffline {
                        Button {
                            dismiss()
                            onReloadPage()
                        } label: {
                            Label("换线重载本页", systemImage: "arrow.clockwise")
                        }
                    }

                    Button {
                        if let img = currentMedia?.image {
                            dismiss()
                            onSaveToPhotos(img)
                        }
                    } label: {
                        Label("保存到系统相册", systemImage: "photo.badge.arrow.down")
                    }
                    .disabled(currentMedia == nil)

                    Button {
                        if let url = currentMedia?.fileURL {
                            dismiss()
                            onShareFile(url)
                        }
                    } label: {
                        Label("分享或保存到文件", systemImage: "square.and.arrow.up")
                    }
                    .disabled(currentMedia == nil)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("阅读设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

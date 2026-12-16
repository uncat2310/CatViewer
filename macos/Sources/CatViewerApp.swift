import SwiftUI
import UniformTypeIdentifiers

@main
struct CatViewerApp: App {
    @NSApplicationDelegateAdaptor(MacDelegate.self) private var delegate
    @State private var model = MacModel()
    @Environment(\.openWindow) private var openWindow
    private let testing = NSClassFromString("XCTestCase") != nil

    var body: some Scene {
        Window("CatViewer", id: "library") {
            Group {
                if testing {
                    EmptyView()
                } else if model.ready {
                    CatalogView(model: model)
                } else {
                    ProgressView("正在打开书库…")
                }
            }
            .frame(minWidth: 740, minHeight: 480)
            .task {
                if !testing {
                    delegate.model = model
                    await model.start()
                    model.syncHistory()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                if model.ready && !testing {
                    model.historySync.activated(model.library, update: model.updateHistory)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
                if model.ready && !testing {
                    model.historySync.flushTurns(model.library, update: model.updateHistory)
                }
            }
            .onOpenURL { if $0.isFileURL { openWindow(value: Book.file($0)) } }
            .dropDestination(for: URL.self) { urls, _ in
                let local = urls.filter(\.isFileURL)
                for url in local { openWindow(value: Book.file(url)) }
                return !local.isEmpty
            }
            .errorAlert($model.message)
        }
        .defaultSize(width: 1020, height: 660)
        .commands {
            SidebarCommands()
            CommandGroup(after: .appInfo) {
                UpdateMenuItem(model: model)
            }
            CommandGroup(replacing: .newItem) {
                Button("显示书库") { openWindow(id: "library") }.keyboardShortcut("1")
                Button("打开…") { openFiles(openWindow) }.keyboardShortcut("o")
            }
            ReaderCommands()
        }

        WindowGroup("阅读", for: Book.self) { $book in
            Group {
                if let book, model.ready {
                    ReaderHost(model: model, book: book).id(book)
                } else {
                    ProgressView()
                }
            }
            .frame(minWidth: 460, minHeight: 340)
            .task {
                delegate.model = model
                await model.start()
            }
        }
        .defaultSize(width: 940, height: 860)
        .handlesExternalEvents(matching: [])

        Settings {
            MacSettings(model: model).task { await model.start() }
        }.windowResizability(.contentSize)
    }
}

private final class MacDelegate: NSObject, NSApplicationDelegate {
    weak var model: MacModel?

    func applicationWillTerminate(_ notification: Notification) {
        model?.library.flushBeforeTermination()
    }
}

@MainActor
func openFiles(_ open: OpenWindowAction) {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = true
    panel.allowedContentTypes = [.image, .zip, .folder, UTType(filenameExtension: "cbz") ?? .archive]
    panel.begin { response in
        if response == .OK {
            for url in panel.urls { open(value: Book.file(url)) }
        }
    }
}

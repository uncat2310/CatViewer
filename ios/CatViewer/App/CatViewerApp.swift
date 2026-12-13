import SwiftUI

@main
struct CatViewerApp: App {
    @State private var appState = AppState()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(appState)
                .preferredColorScheme(appState.preferences.appearance.colorScheme)
                .tint(CatTheme.accent)
                .onAppear {
                    appState.onAppAppear()
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background || phase == .inactive {
                        appState.flushPendingWrites()
                    }
                }
        }
    }
}

import BackgroundTasks
import SwiftUI
import UIKit

final class CatAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: BackgroundSessionCoordinator.processingTaskID,
            using: nil
        ) { task in
            guard let processingTask = task as? BGProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            Task { @MainActor in
                if let dm = BackgroundSessionCoordinator.shared.downloadManager {
                    dm.handleBackgroundProcessingTask(processingTask)
                } else {
                    processingTask.setTaskCompleted(success: false)
                }
            }
        }
        return true
    }

    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        Task { @MainActor in
            BackgroundSessionCoordinator.shared.registerSystemCompletionHandler(completionHandler, for: identifier)
        }
    }
}

@main
struct CatViewerApp: App {
    @UIApplicationDelegateAdaptor(CatAppDelegate.self) private var appDelegate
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
                    switch phase {
                    case .active:
                        appState.syncHistory()
                        appState.downloadManager.resumeBackgroundInterrupted()
                    case .background:
                        appState.syncHistory(0)
                        appState.flushPendingWrites()
                        appState.downloadManager.scheduleBackgroundContinuationIfNeeded()
                    case .inactive:
                        appState.flushPendingWrites()
                    @unknown default:
                        break
                    }
                }
        }
    }
}

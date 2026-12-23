import ClockKit
import SwiftUI
import WatchKit

@main struct FreeAPSApp: App {
    @WKApplicationDelegateAdaptor(WatchAppDelegate.self) private var delegate
    @StateObject var state = WatchStateModel.shared

    @SceneBuilder var body: some Scene {
        WindowGroup {
            MainView()
                .environmentObject(state)
        }

//        WKNotificationScene(controller: NotificationController.self, category: "FreeAPSCategory")
    }
}

/// Keeps the watch face up to date while the app is not open
final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    private static let pause: TimeInterval = 15 * 60

    func applicationDidFinishLaunching() {
        // The link to the phone has to be there also when the system starts the app in the background
        _ = WatchStateModel.shared
        CLKComplicationServer.sharedInstance().reloadComplicationDescriptors()
        scheduleRefresh()
    }

    func applicationDidEnterBackground() {
        scheduleRefresh()
    }

    private func scheduleRefresh() {
        WKApplication.shared().scheduleBackgroundRefresh(
            withPreferredDate: Date().addingTimeInterval(Self.pause),
            userInfo: nil
        ) { _ in }
    }

    func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
        for task in backgroundTasks {
            switch task {
            case let refresh as WKApplicationRefreshBackgroundTask:
                scheduleRefresh()
                WatchStateModel.shared.refreshInBackground {
                    refresh.setTaskCompletedWithSnapshot(false)
                }
            case let connectivity as WKWatchConnectivityRefreshBackgroundTask:
                // The data comes through the session delegate right after the start
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    connectivity.setTaskCompletedWithSnapshot(false)
                }
            case let snapshot as WKSnapshotRefreshBackgroundTask:
                snapshot.setTaskCompleted(restoredDefaultState: true, estimatedSnapshotExpiration: .distantFuture, userInfo: nil)
            default:
                task.setTaskCompletedWithSnapshot(false)
            }
        }
    }
}

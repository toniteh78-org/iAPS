import AppIntents
import Foundation

/// iOS ends every live activity after 8 hours and the app can start a new one only while it is open.
/// Run from a Shortcuts automation, for example before going to bed, this action starts it again.
struct RefreshLiveActivityIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Refresh Live Activity"
    static let description = IntentDescription(
        "Starts the glucose card on the lock screen again. iOS removes it after 8 hours."
    )

    @MainActor func perform() async throws -> some IntentResult {
        await LiveActivityBridge.refresh()
        return .result()
    }
}

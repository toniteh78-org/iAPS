import AudioToolbox
import Foundation
import LoopKit
import SwiftUI
import Swinject
import UIKit
import UserNotifications

protocol UserNotificationsManager {}

enum GlucoseSourceKey: String {
    case transmitterBattery
    case nightscoutPing
    case description
}

enum NotificationAction: String {
    static let key = "action"

    case snooze
}

protocol BolusFailureObserver {
    func bolusDidFail()
}

final class BaseUserNotificationsManager: NSObject, UserNotificationsManager, Injectable {
    private enum Identifier: String {
        case glucocoseNotification = "FreeAPS.glucoseNotification"
        case carbsRequiredNotification = "FreeAPS.carbsRequiredNotification"
        case noLoopFirstNotification = "FreeAPS.noLoopFirstNotification"
        case noLoopSecondNotification = "FreeAPS.noLoopSecondNotification"
        case bolusFailedNotification = "FreeAPS.bolusFailedNotification"
        case bolusNotStopped = "FreeAPS.bolusNotStopped"
        case bolusNotStoppedReminder = "FreeAPS.bolusNotStoppedReminder"
    }

    @Injected() private var settingsManager: SettingsManager!
    @Injected() private var broadcaster: Broadcaster!
    @Injected() private var glucoseStorage: GlucoseStorage!
    @Injected() private var apsManager: APSManager!
    @Injected() private var deviceDataManager: DeviceDataManager!
    @Injected() private var router: Router!
    @Injected() private var deviceAlertManager: DeviceAlertManager!
    @Injected() private var userNotificationCenterDelegate: UserNotificationCenterDelegate!

    @Persisted(key: "UserNotificationsManager.snoozeUntilDate") private var snoozeUntilDate: Date = .distantPast

    /// A bolus was not stopped and iAPS was not opened since then. Only used on the main queue.
    private var remindsOfBolus = false

    private let center = UNUserNotificationCenter.current()
    private var lifetime = Lifetime()

    init(resolver: Resolver) {
        super.init()
        injectServices(resolver)
        // The delegate is installed on the center in AppDelegate at launch (so a response that launched
        // the app is not lost); only the back-reference to this manager is wired here. Responses that
        // arrived before this point were buffered by the delegate and are flushed by `attach`.
        userNotificationCenterDelegate.attach(manager: self)
        registerDeviceAlertCategory()
        broadcaster.register(GlucoseObserver.self, observer: self)
        broadcaster.register(SuggestionObserver.self, observer: self)
        broadcaster.register(BolusFailureObserver.self, observer: self)
        broadcaster.register(BolusStopObserver.self, observer: self)

        requestNotificationPermissionsIfNeeded()
        sendGlucoseNotification()
        subscribeOnLoop()

        Foundation.NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.endBolusReminder() }
            .store(in: &lifetime)
    }

    // MARK: - A bolus which was not stopped

    /// At once, because then it can still be stopped at the pump, and every five minutes until iAPS is opened.
    /// iOS repeats it, also when iAPS is asleep. It goes to the watch when the phone is locked.
    private func notifyBolusNotStopped() {
        guard settingsManager.settings.bolusStopAlert else { return }

        ensureCanSendNotification {
            let title = NSLocalizedString("The bolus is NOT stopped", comment: "Notification")
            self.addRequest(
                identifier: .bolusNotStopped,
                content: self.bolusContent(
                    title,
                    NSLocalizedString("Stop it at the pump. iAPS goes on trying.", comment: "The bolus is not stopped")
                ),
                deleteOld: true
            )
            DispatchQueue.main.async {
                // The card is on the screen already
                guard UIApplication.shared.applicationState != .active else { return }
                self.remindsOfBolus = true
                self.remindOfBolus(NSLocalizedString("You wanted to stop it. Open iAPS.", comment: "The bolus is not stopped"))
            }
        }
    }

    private func remindOfBolus(_ body: String) {
        addRequest(
            identifier: .bolusNotStoppedReminder,
            content: bolusContent(NSLocalizedString("The bolus is NOT stopped", comment: "Notification"), body),
            deleteOld: true,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 5 * 60, repeats: true)
        )
    }

    private func bolusContent(_ title: String, _ body: String) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.interruptionLevel = .timeSensitive
        content.title = title
        content.body = body
        addPicture(
            NotificationPicture(
                kind: .bolus,
                title: NSLocalizedString("Bolus", comment: ""),
                detail: NSLocalizedString("not stopped", comment: "On the picture of a notification")
            ),
            to: content
        )
        // Without a sound the watch does not tap. It has a switch of its own.
        content.sound = .default
        return content
    }

    private func updateBolusReminder(_ stop: BolusStop) {
        DispatchQueue.main.async {
            if stop.phase == .stopped, !stop.isUncertain {
                self.endBolusReminder()
                return
            }
            guard self.remindsOfBolus, let delivered = stop.delivered else { return }
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.maximumFractionDigits = 2
            self.remindOfBolus(String(
                format: NSLocalizedString(
                    "You wanted to stop it, but %@ of %@ U were given. Open iAPS.",
                    comment: "The bolus is not stopped"
                ),
                formatter.string(from: delivered as NSNumber) ?? "",
                formatter.string(from: stop.amount as NSNumber) ?? ""
            ))
        }
    }

    private func endBolusReminder() {
        remindsOfBolus = false
        let identifiers = [Identifier.bolusNotStopped.rawValue, Identifier.bolusNotStoppedReminder.rawValue]
        // A little later: a request may be on its way
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            guard !self.remindsOfBolus else { return }
            self.center.removePendingNotificationRequests(withIdentifiers: identifiers)
            self.center.removeDeliveredNotifications(withIdentifiers: identifiers)
        }
    }

    private func subscribeOnLoop() {
        apsManager.lastLoopDateSubject
            .sink { [weak self] date in
                self?.scheduleMissingLoopNotifiactions(date: date)
            }
            .store(in: &lifetime)
    }

    private func registerDeviceAlertCategory() {
        let acknowledgeAction = UNNotificationAction(
            identifier: DeviceAlertNotification.acknowledgeActionIdentifier,
            title: NSLocalizedString("OK", comment: "Acknowledge a device alert"),
            options: []
        )
        let category = UNNotificationCategory(
            identifier: DeviceAlertNotification.categoryIdentifier,
            actions: [acknowledgeAction],
            intentIdentifiers: [],
            options: .customDismissAction
        )
        // The only categories the app registers, so replace the set outright rather than read and merge.
        center.setNotificationCategories(NotificationReply.categories.union([category]))
    }

    /// Both only hand the record to `DeviceAlertManager`, which queues it, so the notification delegate
    /// can stay synchronous and call its completion handler on the main thread it was invoked on, which
    /// UIKit requires.
    fileprivate func deviceAlertWillPresent(recordIdentifier: String) {
        deviceAlertManager.notificationWillPresent(recordIdentifier: recordIdentifier)
    }

    fileprivate func deviceAlertWasOpened(recordIdentifier: String) {
        deviceAlertManager.notificationWasOpened(recordIdentifier: recordIdentifier)
    }

    fileprivate func acknowledgeDeviceAlert(recordIdentifier: String, identity: AlertIdentity?) async {
        guard let identity else {
            // No identity to route back to a device; all that is left is to record the delivery.
            deviceAlertManager.notificationWillPresent(recordIdentifier: recordIdentifier)
            return
        }
        await deviceDataManager.acknowledgeDeviceAlert(identity, recordIdentifier: recordIdentifier)
    }

    fileprivate func handleNotificationAction(_ action: NotificationAction) {
        switch action {
        case .snooze:
            router.mainModalScreen.send(.snooze)
        }
    }

    private func addAppBadge(glucose: Int?) {
        guard let glucose = glucose, settingsManager.settings.glucoseBadge else {
            DispatchQueue.main.async {
                UIApplication.shared.applicationIconBadgeNumber = 0
            }
            return
        }

        let badge: Int
        if settingsManager.settings.units == .mmolL {
            badge = Int(round(Double((glucose * 10).asMmolL)))
        } else {
            badge = glucose
        }

        DispatchQueue.main.async {
            UIApplication.shared.applicationIconBadgeNumber = badge
        }
    }

    private func notifyCarbsRequired(_ carbs: Int) {
        guard settingsManager.settings.carbsRequiredAlert,
              Decimal(carbs) >= settingsManager.settings.carbsRequiredThreshold,
              !CarbsPause.isOn
        else { return
        }
        let sound = settingsManager.settings.carbSound
        let (last, delta) = lastGlucose()

        // The alarm of the low glucose has just come, with its sound. It gets the carbs too instead of a second one.
        // When it has no sound, the carbs keep their own notification with their own sound.
        if glucoseStorage.alarm == .low, settingsManager.settings.lowAlert, settingsManager.settings.hypoSound != "Silent",
           snoozeUntilDate <= Date(), let value = last?.glucose
        {
            ensureCanSendNotification {
                let content = self.lowContent(value, delta: delta, carbs: carbs)
                // The snooze still opens when it is tapped
                if self.settingsManager.settings.useAlarmSound {
                    content.userInfo[NotificationAction.key] = NotificationAction.snooze.rawValue
                }
                self.addRequest(identifier: .glucocoseNotification, content: content, deleteOld: true)
                self.remove(.carbsRequiredNotification)
            }
            return
        }

        ensureCanSendNotification {
            var titles: [String] = []

            let content = UNMutableNotificationContent()

            if self.snoozeUntilDate > Date() {
                titles.append(NSLocalizedString("(Snoozed)", comment: "(Snoozed)"))
            } else {
                if sound == "Default" {
                    if self.settingsManager.settings.useAlarmSound {
                        content.sound = .default
                    }
                } else if sound != "Silent" {
                    self.playSoundIfNeeded(sound: sound)
                }
            }

            titles.append(String(format: NSLocalizedString("Eat %d g", comment: "Carbs required"), carbs))

            content.interruptionLevel = .timeSensitive
            content.title = titles.joined(separator: " ")
            content.body = last?.glucose.map { self.nowText($0, delta: delta) } ?? ""
            content.categoryIdentifier = NotificationReply.carbsCategory
            self.addPicture(
                NotificationPicture(
                    kind: .carbs,
                    title: "\(carbs)\u{2009}" +
                        NSLocalizedString(" g", comment: "gram of carbs").trimmingCharacters(in: .whitespaces),
                    detail: self.lowercasedStart(content.body),
                    showsTitleAlone: true
                ),
                to: content
            )

            self.addRequest(identifier: .carbsRequiredNotification, content: content, deleteOld: true)
        }
    }

    // MARK: - The words and pictures of the notifications

    private func addPicture(_ picture: NotificationPicture, to content: UNMutableNotificationContent) {
        // Without the picture the notification is sent all the same
        if let attachment = picture.attachment() { content.attachments = [attachment] }
    }

    private func remove(_ identifier: Identifier) {
        center.removeDeliveredNotifications(withIdentifiers: [identifier.rawValue])
        center.removePendingNotificationRequests(withIdentifiers: [identifier.rawValue])
    }

    /// The last value, and how much it has changed when the one before it is not older than usual
    private func lastGlucose() -> (last: BloodGlucose?, delta: Int?) {
        let glucose = glucoseStorage.retrieveRaw()
        guard let last = glucose.last, let value = last.glucose else { return (nil, nil) }
        guard glucose.count >= 2, let before = glucose[glucose.count - 2].glucose,
              last.dateString.timeIntervalSince(glucose[glucose.count - 2].dateString) < 7 * 60
        else { return (last, nil) }
        return (last, value - before)
    }

    private func text(_ mgdl: Int, _ formatter: NumberFormatter) -> String {
        let units = settingsManager.settings.units
        return formatter.string(from: Double(units == .mmolL ? mgdl.asMmolL : Decimal(mgdl)) as NSNumber) ?? "\(mgdl)"
    }

    /// "Now 78 and falling"
    private func nowText(_ glucose: Int, delta: Int?) -> String {
        let value = text(glucose, glucoseFormatter)
        let change = delta ?? 0
        let format = change < 0 ? NSLocalizedString("Now %@ and falling", comment: "The glucose") :
            change > 0 ? NSLocalizedString("Now %@ and rising", comment: "The glucose") :
            NSLocalizedString("Now %@", comment: "The glucose")
        return String(format: format, value)
    }

    /// "Falls by 8 in 5 min"
    private func changeText(_ delta: Int?) -> String {
        guard let delta else { return "" }
        guard delta != 0 else { return NSLocalizedString("Not changing", comment: "The glucose") }
        return String(
            format: delta < 0 ? NSLocalizedString("Falls by %@ in 5 min", comment: "The glucose") :
                NSLocalizedString("Rises by %@ in 5 min", comment: "The glucose"),
            text(abs(delta), glucoseFormatter)
        )
    }

    private func lowercasedStart(_ text: String) -> String { text.prefix(1).lowercased() + text.dropFirst() }

    /// A low glucose, alone or with the carbs which are needed for it. The sound is set by the caller.
    private func lowContent(_ glucose: Int, delta: Int?, carbs: Int?) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        let value = text(glucose, glucoseFormatter)
        content.interruptionLevel = .timeSensitive
        content.title = carbs.map {
            String(format: NSLocalizedString("Low %1$@, eat %2$d g", comment: "Notification"), value, $0)
        } ?? String(format: NSLocalizedString("Low %@", comment: "Notification"), value)
        content.body = changeText(delta) + infoBody()
        if carbs != nil { content.categoryIdentifier = NotificationReply.carbsCategory }
        addPicture(
            NotificationPicture(
                kind: .low, title: value, detail: lowercasedStart(changeText(delta)), showsTitleAlone: true
            ),
            to: content
        )
        return content
    }

    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter
    }()

    private func missingLoopContent(_ minutes: Int, last: Date) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.interruptionLevel = .timeSensitive
        content.title = String(format: NSLocalizedString("No loop for %d min", comment: "Notification"), minutes)
        if last > Date().addingTimeInterval(-86400) {
            content.body = String(
                format: NSLocalizedString("The last one was at %@", comment: "The loop"), Self.clock.string(from: last)
            )
        }
        addPicture(
            NotificationPicture(
                kind: .loop,
                title: "\(minutes) " + NSLocalizedString("min", comment: "Short form for minutes"),
                detail: NSLocalizedString("without a loop", comment: "On the picture of a notification")
            ),
            to: content
        )
        return content
    }

    private func scheduleMissingLoopNotifiactions(date: Date) {
        let sound = settingsManager.settings.missingLoops
        ensureCanSendNotification {
            let firstInterval = 20 // min
            let secondInterval = 40 // min

            let firstContent = self.missingLoopContent(firstInterval, last: date)
            if sound { firstContent.sound = .default }

            let secondContent = self.missingLoopContent(secondInterval, last: date)
            if sound { secondContent.sound = .default }

            let firstTrigger = UNTimeIntervalNotificationTrigger(timeInterval: 60 * TimeInterval(firstInterval), repeats: false)
            let secondTrigger = UNTimeIntervalNotificationTrigger(timeInterval: 60 * TimeInterval(secondInterval), repeats: false)

            self.addRequest(
                identifier: .noLoopFirstNotification,
                content: firstContent,
                deleteOld: true,
                trigger: firstTrigger
            )
            self.addRequest(
                identifier: .noLoopSecondNotification,
                content: secondContent,
                deleteOld: true,
                trigger: secondTrigger
            )
        }
    }

    private func notifyBolusFailure() {
        let sound = settingsManager.settings.bolusFailure
        ensureCanSendNotification {
            let title = NSLocalizedString("The bolus may not have been given", comment: "Notification")
            let body = NSLocalizedString("Look at the history before you repeat it", comment: "The bolus")

            let content = UNMutableNotificationContent()
            content.interruptionLevel = .timeSensitive
            content.title = title
            content.body = body
            self.addPicture(
                NotificationPicture(
                    kind: .bolus,
                    title: NSLocalizedString("Bolus", comment: ""),
                    detail: NSLocalizedString("may not have been given", comment: "On the picture of a notification")
                ),
                to: content
            )
            if sound == "Default" {
                if self.settingsManager.settings.useAlarmSound {
                    content.sound = .default
                }
            } else if sound != "Silent" {
                self.playSoundIfNeeded(sound: sound)
            }

            self.addRequest(
                identifier: .bolusFailedNotification,
                content: content,
                deleteOld: true
            )
        }
    }

    private func sendGlucoseNotification() {
        addAppBadge(glucose: nil)

        let glucose = glucoseStorage.retrieveRaw()
        guard let lastGlucose = glucose.last, let glucoseValue = lastGlucose.glucose else { return }

        addAppBadge(glucose: lastGlucose.glucose)

        guard glucoseStorage.alarm != nil || settingsManager.settings.glucoseNotificationsAlways else {
            return
        }

        ensureCanSendNotification {
            var titles: [String] = []
            var sound: String = "New/Anticipalte.caf"
            var alert = true

            switch self.glucoseStorage.alarm {
            case .none:
                titles.append(NSLocalizedString("Glucose", comment: "Glucose"))
                sound = "Silent"
            case .low:
                titles.append(NSLocalizedString("LOWALERT!", comment: "LOWALERT!"))
                sound = self.settingsManager.settings.hypoSound
                alert = self.settingsManager.settings.lowAlert
            case .high:
                titles.append(NSLocalizedString("HIGHALERT!", comment: "HIGHALERT!"))
                sound = self.settingsManager.settings.hyperSound
                alert = self.settingsManager.settings.highAlert
            case .ascending:
                titles.append(NSLocalizedString("RAPIDLY ASCENDING GLUCOSE!", comment: "RAPIDLY ASCENDING GLUCOSE!"))
                sound = self.settingsManager.settings.ascending
                alert = self.settingsManager.settings.ascendingAlert
            case .descending:
                titles.append(NSLocalizedString("RAPIDLY DESCENDING GLUCOSE!", comment: "RAPIDLY DESCENDING GLUCOSE!"))
                sound = self.settingsManager.settings.descending
                alert = self.settingsManager.settings.descendingAlert
            }

            let delta = glucose.count >= 2 ? glucoseValue - (glucose[glucose.count - 2].glucose ?? 0) : nil
            let body = self.glucoseText(glucoseValue: glucoseValue, delta: delta, direction: lastGlucose.direction) + self
                .infoBody()

            if self.snoozeUntilDate > Date() {
                titles.append(NSLocalizedString("(Snoozed)", comment: "(Snoozed)"))
            } else if alert {
                let isLow = self.glucoseStorage.alarm == .low
                let content = isLow ? self.lowContent(glucoseValue, delta: self.lastGlucose().delta, carbs: nil) :
                    UNMutableNotificationContent()
                // Only an actual alarm earns the right to break through Focus. The `.none` case is
                // the routine reading posted by `glucoseNotificationsAlways`, which arrives every
                // cycle and stays an ordinary notification.
                content.interruptionLevel = self.glucoseStorage.alarm == nil ? .active : .timeSensitive
                if !isLow {
                    content.title = titles.joined(separator: " ")
                    content.body = body
                }

                if sound != "Silent", self.settingsManager.settings.useAlarmSound {
                    content.userInfo[NotificationAction.key] = NotificationAction.snooze.rawValue
                    if sound == "Default" {
                        content.sound = .default
                    } else {
                        self.playSoundIfNeeded(sound: sound)
                    }
                }

                self.addRequest(identifier: .glucocoseNotification, content: content, deleteOld: true)
            }
        }
    }

    private func glucoseText(glucoseValue: Int, delta: Int?, direction: BloodGlucose.Direction?) -> String {
        let units = settingsManager.settings.units
        let glucoseText = glucoseFormatter
            .string(from: Double(
                units == .mmolL ? glucoseValue
                    .asMmolL : Decimal(glucoseValue)
            ) as NSNumber)! + " " + NSLocalizedString(units.rawValue, comment: "units")
        let directionText = direction?.symbol ?? "↔︎"
        let deltaText = delta
            .map {
                self.deltaFormatter
                    .string(from: Double(
                        units == .mmolL ? $0
                            .asMmolL : Decimal($0)
                    ) as NSNumber)!
            } ?? "--"

        return glucoseText + " " + directionText + " " + deltaText
    }

    private func infoBody() -> String {
        guard settingsManager.settings.addSourceInfoToGlucoseNotifications,
              let info = deviceDataManager.cgmInfo()
        else {
            return ""
        }

        var body = ""

        // Description
        if let description = info.description {
            body.append("\n" + description)
        }

        // Transmitter battery
        if let transmitterBattery = info.transmitterBattery {
            body.append(
                "\n"
                    + String(
                        format: NSLocalizedString("Transmitter: %@%%", comment: "Transmitter: %@%%"),
                        "\(transmitterBattery)"
                    )
            )
        }

        return body
    }

    private func requestNotificationPermissionsIfNeeded() {
        center.getNotificationSettings { settings in
            debug(.service, "UNUserNotificationCenter.authorizationStatus: \(String(describing: settings.authorizationStatus))")
            if ![.authorized, .provisional].contains(settings.authorizationStatus) {
                self.requestNotificationPermissions()
            }
        }
    }

    private func requestNotificationPermissions() {
        debug(.service, "requestNotificationPermissions")
        center.requestAuthorization(options: [.badge, .sound, .alert]) { granted, error in
            if granted {
                debug(.service, "requestNotificationPermissions was granted")
            } else {
                warning(.service, "requestNotificationPermissions failed", error: error)
            }
        }
    }

    private func ensureCanSendNotification(_ completion: @escaping () -> Void) {
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
                warning(.service, "ensureCanSendNotification failed, authorization denied")
                return
            }

            debug(.service, "Sending notification was allowed")

            completion()
        }
    }

    private func addRequest(
        identifier: Identifier,
        content: UNMutableNotificationContent,
        deleteOld: Bool = false,
        trigger: UNNotificationTrigger? = nil
    ) {
        let request = UNNotificationRequest(identifier: identifier.rawValue, content: content, trigger: trigger)

        if deleteOld {
            DispatchQueue.main.async {
                self.center.removeDeliveredNotifications(withIdentifiers: [identifier.rawValue])
                self.center.removePendingNotificationRequests(withIdentifiers: [identifier.rawValue])
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            self.center.add(request) { error in
                if let error = error {
                    warning(.service, "Unable to addNotificationRequest", error: error)
                    return
                }

                debug(.service, "Sending \(identifier) notification")
            }
        }
    }

    private func playSoundIfNeeded(sound: String) {
        guard settingsManager.settings.useAlarmSound, snoozeUntilDate < Date() else { return }
        guard sound != "Silent" else { return }

        Self.stopPlaying = false
        playSound(sound: sound)
    }

    private func playSoundWithoutSnooze(_ sound: String) {
        guard settingsManager.settings.useAlarmSound else { return }
        guard sound != "Silent" else { return }

        Self.stopPlaying = false
        playSound(sound: sound)
    }

    static var soundID: UInt32 = 1336
    private static var stopPlaying = false

    private func playSound(times: Int = 1, sound: String) {
        guard times > 0, !Self.stopPlaying else {
            return
        }
        let path = "/System/Library/Audio/UISounds/" + sound
        let soundURL = URL(string: path)
        AudioServicesCreateSystemSoundID(soundURL! as CFURL, &Self.soundID)

        AudioServicesPlaySystemSoundWithCompletion(SystemSoundID(Self.soundID)) {
            self.playSound(times: times - 1, sound: sound)
        }
    }

    static func stopSound() {
        stopPlaying = true
        AudioServicesDisposeSystemSoundID(soundID)
    }

    private var glucoseFormatter: NumberFormatter {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        if settingsManager.settings.units == .mmolL {
            formatter.minimumFractionDigits = 1
            formatter.maximumFractionDigits = 1
        }
        formatter.roundingMode = .halfUp
        return formatter
    }

    private var deltaFormatter: NumberFormatter {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 1
        formatter.positivePrefix = "+"
        return formatter
    }
}

extension BaseUserNotificationsManager: GlucoseObserver {
    func glucoseDidUpdate(_: [BloodGlucose]) {
        sendGlucoseNotification()
    }
}

extension BaseUserNotificationsManager: SuggestionObserver {
    func suggestionDidUpdate(_ suggestion: Suggestion) {
        guard let carndRequired = suggestion.carbsReq else { return }
        notifyCarbsRequired(Int(carndRequired))
    }
}

extension BaseUserNotificationsManager: BolusStopObserver {
    func bolusStopDidFail(_: BolusStop) {
        notifyBolusNotStopped()
    }

    func bolusStopDidEnd(_ stop: BolusStop) {
        updateBolusReminder(stop)
    }
}

extension BaseUserNotificationsManager: BolusFailureObserver {
    func bolusDidFail() {
        notifyBolusFailure()
    }
}

/// UIKit hands the delegate a plain, non-Sendable closure, and `UNUserNotificationCenterDelegate` is
/// not main-actor annotated, so carrying one across an `await` needs a box. Safe as unchecked: the
/// handler is called exactly once and nothing else ever reads it. `callAsFunction` is `@MainActor`
/// because UIKit asserts if these are called anywhere else - that way it cannot be called wrongly.
private final class NotificationCompletion: @unchecked Sendable {
    private let handler: () -> Void

    init(_ handler: @escaping () -> Void) {
        self.handler = handler
    }

    @MainActor func callAsFunction() {
        handler()
    }
}

/// Keeps the app running while a device alert acknowledged from a notification action is on its way
/// to the device (the app is in the background then, and an Omnipod round trip takes seconds).
///
/// `end()` is idempotent: both the normal completion and the expiration handler call it, and the
/// identifier is invalidated before `endBackgroundTask`, so the task is ended exactly once.
@MainActor private final class DeviceAlertBackgroundTask {
    private var identifier: UIBackgroundTaskIdentifier = .invalid

    func begin() {
        identifier = UIApplication.shared.beginBackgroundTask(withName: "acknowledge device alert") { [weak self] in
            // UIKit calls the expiration handler on the main thread and may terminate the app if the
            // task is still open when the handler returns, so it is ended synchronously, right here.
            MainActor.assumeIsolated {
                self?.end()
            }
        }
    }

    func end() {
        let identifier = self.identifier
        guard identifier != .invalid else { return }
        self.identifier = .invalid
        UIApplication.shared.endBackgroundTask(identifier)
    }
}

/// Shared between `AppDelegate`, which installs it at launch, and `BaseUserNotificationsManager`, which
/// wires itself in once created (the services are only built once protected data is available, so
/// responses - including the one that launched the app - can arrive first). Only device-alert responses
/// are buffered and replayed by `attach(manager:)`: those carry an acknowledgement that must reach the
/// device. Every other response (glucose/loop notifications, snooze actions, ...) arriving before the
/// manager is completed at once and dropped, as it was before the buffer existed.
///
/// `@unchecked Sendable` invariant: every piece of mutable state (`_manager`, `pendingResponses`) is
/// touched only inside `lock`, and nothing is handed out of the lock except values the caller then owns.
/// The lock is never held across a call into the manager or a completion handler.
final class UserNotificationCenterDelegate: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    private let lock = NSLock(label: "UserNotificationCenterDelegate")
    private weak var _manager: BaseUserNotificationsManager?
    /// Device-alert responses received before the manager was wired, oldest first. Their completion
    /// handlers are deliberately *not* called while they sit here - iOS waits for the answer until the
    /// response has actually been handled. If the manager is never wired (startup failed) they are never
    /// called and iOS eventually logs a warning; that is accepted rather than papered over with a timer,
    /// because calling the handler early would silently drop a device-alert acknowledgement. Only
    /// device-alert responses are held to that standard; the rest are completed immediately.
    private var pendingResponses: [(response: UNNotificationResponse, completion: NotificationCompletion)] = []

    private var manager: BaseUserNotificationsManager? {
        lock.perform { _manager }
    }

    /// Stores the back-reference and replays anything that arrived before it, in order.
    func attach(manager: BaseUserNotificationsManager) {
        let pending: [(response: UNNotificationResponse, completion: NotificationCompletion)] = lock.perform {
            _manager = manager
            let pending = pendingResponses
            pendingResponses = []
            return pending
        }
        for entry in pending {
            handle(response: entry.response, completion: entry.completion, manager: manager)
        }
    }

    func userNotificationCenter(
        _: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        if let recordIdentifier = DeviceAlertNotification.recordIdentifier(from: notification.request.content) {
            // iOS needs the presentation options right now, so this cannot be buffered. Without a manager
            // the delivery simply is not recorded; the notification is still presented as usual.
            manager?.deviceAlertWillPresent(recordIdentifier: recordIdentifier)
            // `.list` is what keeps a notification delivered in the foreground in Notification Centre
            // and on the lock screen; without it iOS shows the banner once and discards it, leaving
            // nothing to act on later. An alert with no foreground content is not bannered over the app
            // (the in-app card is the foreground surface) but is still listed, as Loop does.
            completionHandler(
                DeviceAlertNotification.hasForegroundContent(notification.request.content) ?
                    [.banner, .badge, .sound, .list] : [.badge, .sound, .list]
            )
            return
        }
        completionHandler([.banner, .badge, .sound])
    }

    func userNotificationCenter(
        _: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let completion = NotificationCompletion(completionHandler)
        // A button under a notification of the cannula or the carbs. It needs none of the services, so it also works
        // when it has just launched iAPS.
        if let reply = NotificationReply(rawValue: response.actionIdentifier) {
            Task { @MainActor in
                reply.carryOut()
                // A moment for what is planned and drawn anew
                try? await Task.sleep(for: .seconds(1))
                completion()
            }
            return
        }
        let isDeviceAlert = DeviceAlertNotification.recordIdentifier(from: response.notification.request.content) != nil
        // Checked and buffered under one lock so a response cannot slip between the check and `attach`.
        // Only device-alert responses are worth waiting for; anything else is answered right away.
        let manager: BaseUserNotificationsManager? = lock.perform {
            if let _manager { return _manager }
            if isDeviceAlert {
                pendingResponses.append((response: response, completion: completion))
            }
            return nil
        }
        guard let manager else {
            if !isDeviceAlert { Task { await completion() } }
            return
        }
        handle(response: response, completion: completion, manager: manager)
    }

    /// The one place a response is acted on, used both live and when replaying the buffer. Callable from
    /// any thread: it never touches UIKit itself, and `NotificationCompletion` hops to the main actor.
    private func handle(
        response: UNNotificationResponse,
        completion: NotificationCompletion,
        manager: BaseUserNotificationsManager
    ) {
        if let recordIdentifier = DeviceAlertNotification.recordIdentifier(from: response.notification.request.content) {
            if response.actionIdentifier == DeviceAlertNotification.acknowledgeActionIdentifier ||
                response.actionIdentifier == UNNotificationDismissActionIdentifier
            {
                let identity = DeviceAlertNotification.alertIdentity(from: response.notification.request.content)
                // device acknowledgement can take a while
                Task { @MainActor in
                    let backgroundTask = DeviceAlertBackgroundTask()
                    backgroundTask.begin()
                    await manager.acknowledgeDeviceAlert(
                        recordIdentifier: recordIdentifier,
                        identity: identity
                    )
                    backgroundTask.end()
                    completion()
                }
            } else {
                // Opening the notification is an explicit request to see the alert
                manager.deviceAlertWasOpened(recordIdentifier: recordIdentifier)
                Task { await completion() }
            }
            return
        }

        if let actionRaw = response.notification.request.content.userInfo[NotificationAction.key] as? String,
           let action = NotificationAction(rawValue: actionRaw)
        {
            Task { @MainActor in manager.handleNotificationAction(action) }
        }
        Task { await completion() }
    }
}

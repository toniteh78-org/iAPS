import CoreData
import HealthKit
import SwiftUI
import Swinject

extension Settings {
    struct RootView: BaseView {
        let resolver: Resolver
        @StateObject var state: StateModel
        @State private var showShareSheet = false
        @State private var entity: String = "Readings"
        @State private var deletionAlert = false
        @State private var simulateCrashAlert = false

        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.appPalette) private var palette

        @FetchRequest(
            entity: VNr.entity(),
            sortDescriptors: [NSSortDescriptor(key: "date", ascending: false)], predicate: NSPredicate(
                format: "nr != %@", "" as String
            )
        ) var fetchedVersionNumber: FetchedResults<VNr>

        @FetchRequest(
            entity: OverridePresets.entity(),
            sortDescriptors: [NSSortDescriptor(key: "name", ascending: true)], predicate: NSPredicate(
                format: "name != %@", "" as String
            )
        ) var fetchedProfiles: FetchedResults<OverridePresets>

        init(resolver: Resolver) {
            self.resolver = resolver
            _state = StateObject(wrappedValue: StateModel(resolver: resolver))
        }

        private var theme: AppTheme { AppTheme(palette, colorScheme) }

        var body: some View {
            ScrollView {
                VStack(spacing: 11) {
                    loopCard
                    newerRelease

                    if AppSettings.shared.hideSettingsToggle {
                        Text("To enable settings, go to the App Config section in iOS Settings App")
                            .font(.system(size: 16))
                            .foregroundStyle(theme.label)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(15)
                            .glassCard(22)
                    } else {
                        reportCard
                        devices
                        therapy
                        services
                        algorithm
                        extras
                        hypo
                        developer
                    }

                    version
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .background { GlassPage(kind: .home) }
            .sheet(isPresented: $showShareSheet) {
                ShareSheet(activityItems: state.logItems())
            }
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .navigationTitle("Settings")
            .navigationBarItems(trailing: Button("Close", action: state.hideSettingsModal))
            .navigationBarTitleDisplayMode(.inline)
            .onDisappear(perform: { state.uploadProfileAndSettings(false) })
        }

        // MARK: - Cards on top

        private var loopCard: some View {
            HStack(spacing: 13) {
                Image(systemName: "circle")
                    .font(.system(size: 24, weight: .heavy))
                    .foregroundStyle(state.closedLoop ? theme.inRangeText : theme.secondary)
                    .frame(width: 31)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Closed loop").font(.system(size: 18, weight: .bold)).foregroundStyle(theme.label)
                    Text(versionAndExpiry)
                        .font(.system(size: 13))
                        .foregroundStyle(theme.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 6)
                Toggle("Closed loop", isOn: $state.closedLoop).labelsHidden().tint(theme.inRange)
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 12)
            .glassCard(26, tint: state.closedLoop ? theme.inRange : .gray, strength: state.closedLoop ? 0.36 : 0.2)
        }

        private var versionAndExpiry: String {
            let version = "iAPS " + state.versionNumber
            // Same date the expiry alert counts down to: the profile's for Xcode installs,
            // build date + 90 days for TestFlight (whose profile outlives the build by months).
            guard Bundle.main.profileExpirationDate != nil, let date = BuildExpirationManager.shared.expirationDate else {
                return version
            }
            return version + " · " + NSLocalizedString("the build is valid until", comment: "Before a date") + " " +
                date.formatted(.dateTime.day().month().year())
        }

        @ViewBuilder private var newerRelease: some View {
            if let latest = fetchedVersionNumber.first,
               let nr = Version(main: latest.nr ?? "", dev: latest.dev ?? "")
               .offered(for: state.versionNumber, branch: Version.runningBranchName)
            {
                Text(NSLocalizedString("Newer release available at GitHub: ", comment: "") + nr)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(theme.highText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .glassCard(20, tint: theme.high, strength: 0.25)
            }
        }

        private var reportCard: some View {
            NavigationLink(destination: RptRootView(resolver: resolver)) {
                HStack(spacing: 13) {
                    Image(systemName: "chart.bar.fill")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(theme.insulinText)
                        .frame(width: 31)
                        .accessibilityHidden(true)
                    Text("Report").font(.system(size: 18, weight: .bold)).foregroundStyle(theme.label)
                    Spacer(minLength: 6)
                    Text("days, charts, PDF").font(.system(size: 14.5)).foregroundStyle(theme.secondary)
                    chevron
                }
                .padding(.horizontal, 15)
                .frame(minHeight: 60)
                .glassCard(26, tint: theme.insulin, strength: 0.25)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }

        private var chevron: some View {
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(theme.secondary.opacity(0.7))
                .accessibilityHidden(true)
        }

        // MARK: - Groups

        private var devices: some View {
            group("Devices") {
                link("Pump", .pumpConfig, "cross.case.fill", theme.insulin, value: state.pumpName)
                line
                link("Sensor", .cgm, "sensor.tag.radiowaves.forward.fill", theme.inRange, value: "CGM")
                line
                link("Watch", .watch, "applewatch", theme.label)
            }
        }

        private var therapy: some View {
            group("Therapy") {
                link("Pump Settings", .pumpSettingsEditor, "slider.horizontal.3", theme.insulin)
                line
                link("Basal Profile", .basalProfileEditor(saveNewConcentration: false), "stairs", theme.insulin)
                line
                link("Insulin Sensitivities", .isfEditor, "drop.fill", theme.profile)
                line
                link("Carb Ratios", .crEditor, text: "1:X", theme.high)
                line
                link("Target Glucose", .targetsEditor, "chart.line.flattrend.xyaxis", theme.inRange)
            }
        }

        private var services: some View {
            group("Connections") {
                link("Nightscout", .nighscoutConfig, "moon.fill", theme.ratio)
                line
                if HKHealthStore.isHealthDataAvailable() {
                    link("Apple Health", .healthkit, "heart.fill", .pink)
                    line
                }
                link("Notifications", .notificationsConfig, "bell.fill", theme.low)
            }
        }

        private var algorithm: some View {
            group("Algorithm") {
                link("OpenAPS", .preferencesEditor, "cpu", theme.settings)
                line
                link("Auto ISF", .autoISF, text: "Auto", theme.profile)
                line
                link("Dynamic ISF", .dynamicISF, text: "Dyn", theme.ratio)
                line
                link("Autotune", .autotuneConfig, "wand.and.stars", theme.inRange)
            }
        }

        private var extras: some View {
            group("Additional") {
                Group {
                    link("Bolus Calculator", .bolusCalculatorConfig, "plus.forwardslash.minus", theme.insulin)
                    line
                    link("Fat And Protein Conversion", .fpuConfig, text: "FPU", theme.high)
                    line
                    link("Calendar", .calendar, "calendar", theme.low)
                    line
                    link("Contact Image", .contactTrick, "person.crop.rectangle", theme.profile)
                    line
                }
                Group {
                    link("UI/UX", .uiConfig, "square.grid.2x2.fill", theme.insulin)
                    line
                    link("App Icons", .iconConfig, "app.fill", theme.ratio)
                    line
                    link("Sharing", .sharing, "square.and.arrow.up", theme.settings)
                }
            }
        }

        private var hypo: some View {
            group("Hypo Treatment") {
                Menu {
                    Picker("Profile when low", selection: $state.profileID) {
                        Text("Default  📉").tag("Hypo Treatment")
                        ForEach(fetchedProfiles) { item in
                            Text(item.name ?? "").tag(item.id?.string ?? "")
                        }
                        Text("None").tag("None")
                    }
                } label: {
                    row("Profile when low", SettingsIcon(image: "chart.line.downtrend.xyaxis", color: theme.low), value: hypoName)
                }
                .buttonStyle(.plain)
            }
        }

        private var hypoName: String {
            switch state.profileID {
            case "Hypo Treatment": return NSLocalizedString("Standard", comment: "The usual hypo treatment profile")
            case "None": return NSLocalizedString("None", comment: "")
            default: return fetchedProfiles.first(where: { $0.id == state.profileID })?.name ?? ""
            }
        }

        private var developer: some View {
            group("Developer") {
                HStack(spacing: 12) {
                    SettingsIcon(image: "chevron.left.forwardslash.chevron.right", color: theme.settings)
                    Toggle("Debug options", isOn: $state.debugOptions)
                        .font(.system(size: 16.5, weight: .medium))
                        .foregroundStyle(theme.label)
                        .tint(theme.inRange)
                }
                .frame(minHeight: 50)
                line
                Button { showShareSheet = true } label: {
                    row("Share logs", SettingsIcon(image: "doc.text", color: theme.settings), value: nil)
                }
                .buttonStyle(.plain)
                if state.debugOptions {
                    line
                    debugActions
                    debugFiles
                }
            }
        }

        private var version: some View {
            Text(verbatim: "iAPS v\(state.versionNumber) (\(state.buildNumber))\nBranch: \(state.branch) \(state.copyrightNotice)")
                .font(.system(size: 12))
                .foregroundStyle(theme.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.top, 8)
        }

        // MARK: - Debug options

        @ViewBuilder private var debugActions: some View {
            Group {
                action("NS Upload Profile and Settings", "Upload") { state.uploadProfileAndSettings(true) }
                GlassLine()
                action("Upload Previous Day's Log", "Upload") { state.uploadPreviousDayLog() }
                GlassLine()
                GlassToggleRow(title: "Allow diluted insulin concentration settings", isOn: $state.allowDilution)
                GlassLine()
                GlassToggleRow(title: "Max Override 400%", isOn: $state.extended_overrides)
                GlassLine()
            }
            Group {
                GlassToggleRow(title: "Neglect Carbs in oref0", isOn: $state.noCarbs)
                GlassLine()
                action("Simulate a crash", "Crash", color: theme.low) { simulateCrashAlert = true }
                    .alert("Simulate a crash?", isPresented: $simulateCrashAlert) {
                        Button("Crash", role: .destructive) { CrashReportService.simulateCrash() }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text(
                            "iAPS will stop immediately and must be reopened. If \"Send crash reports\" is on in Sharing, the report is sent at the next start."
                        )
                    }
                GlassLine()
                action("Delete All NS Overrides", "Delete", color: theme.low) { state.deleteOverrides() }
                GlassLine()
                NavigationLink(destination: clearView) { GlassLinkLabel(title: "Delete CoreData database records") }
                    .buttonStyle(.plain)
                GlassLine()
            }
            Group {
                // Re-arm the first-launch onboarding so it replays on the next app
                // start (the version check compares the version STRING, so re-signing
                // the same build won't re-trigger it on its own).
                action("Replay onboarding (new install)", "Reset") {
                    let d = UserDefaults.standard
                    d.removeObject(forKey: IAPSconfig.version)
                    d.set(false, forKey: IAPSconfig.hasSeenWelcome)
                    d.set(false, forKey: IAPSconfig.hasSeenSharingSetup)
                    d.set(false, forKey: IAPSconfig.showUpgradeNotice)
                }
                GlassLine()
                action("Replay onboarding (as upgrade)", "Reset") {
                    // Stale version → isNewVersion() fires the upgrade branch on
                    // next launch (UpgradeNotice; New/Existing skipped). Then the
                    // Sharing step replays.
                    let d = UserDefaults.standard
                    d.set("reset", forKey: IAPSconfig.version)
                    d.set(false, forKey: IAPSconfig.hasSeenSharingSetup)
                }
            }
        }

        private var debugFiles: some View {
            ForEach(Self.files, id: \.file) { item in
                GlassLine()
                GlassLinkLabel(title: LocalizedStringKey(item.title))
                    .navigationLink(to: .configEditor(file: item.file), from: self)
                    .buttonStyle(.plain)
            }
        }

        private static let files: [(title: String, file: String)] = [
            ("Preferences", OpenAPS.Settings.preferences),
            ("Pump Settings", OpenAPS.Settings.settings),
            ("Autosense", OpenAPS.Settings.autosense),
            ("Pump History", OpenAPS.Monitor.pumpHistory),
            ("Temp Basals", OpenAPS.Monitor.tempBasal),
            ("Basal profile", OpenAPS.Settings.basalProfile),
            ("Targets ranges", OpenAPS.Settings.bgTargets),
            ("Temp targets", OpenAPS.Settings.tempTargets),
            ("Meal", OpenAPS.Monitor.meal),
            ("Pump profile", OpenAPS.Settings.pumpProfile),
            ("Profile", OpenAPS.Settings.profile),
            ("Carbs", OpenAPS.Monitor.carbHistory),
            ("Enacted", OpenAPS.Enact.enacted),
            ("Announcements", OpenAPS.FreeAPS.announcements),
            ("Enacted announcements", OpenAPS.FreeAPS.announcementsEnacted),
            ("Overrides Not Uploaded", OpenAPS.Nightscout.notUploadedOverrides),
            ("Autotune", OpenAPS.Settings.autotune),
            ("Glucose", OpenAPS.Monitor.glucose),
            ("Dynamic Variables", OpenAPS.Monitor.dynamicVariables),
            ("Target presets", OpenAPS.FreeAPS.tempTargetsPresets),
            ("Calibrations", OpenAPS.FreeAPS.calibrations),
            ("Middleware", OpenAPS.Middleware.determineBasal),
            ("Statistics", OpenAPS.Monitor.statistics),
            ("Edit settings json", OpenAPS.FreeAPS.settings)
        ]

        // MARK: - Parts of the rows

        private func group<Content: View>(
            _ title: LocalizedStringKey,
            @ViewBuilder _ content: () -> Content
        ) -> some View {
            let rows = content()
            return VStack(spacing: 7) {
                GlassCaption(title: title)
                GlassGroup { rows }
            }
        }

        private var line: some View { GlassLine(leading: 43) }

        private func row(_ title: LocalizedStringKey, _ icon: SettingsIcon, value: String?) -> some View {
            HStack(spacing: 12) {
                icon
                Text(title)
                    .font(.system(size: 16.5, weight: .medium))
                    .foregroundStyle(theme.label)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 6)
                if let value, !value.isEmpty {
                    Text(value).font(.system(size: 15)).foregroundStyle(theme.secondary).lineLimit(1)
                }
                chevron
            }
            .padding(.vertical, 6)
            .frame(minHeight: 50)
            .contentShape(Rectangle())
        }

        private func link(
            _ title: LocalizedStringKey,
            _ screen: Screen,
            _ image: String,
            _ color: Color,
            value: String? = nil
        ) -> some View {
            row(title, SettingsIcon(image: image, color: color), value: value)
                .navigationLink(to: screen, from: self)
                .buttonStyle(.plain)
        }

        private func link(_ title: LocalizedStringKey, _ screen: Screen, text: String, _ color: Color) -> some View {
            row(title, SettingsIcon(text: text, color: color), value: nil)
                .navigationLink(to: screen, from: self)
                .buttonStyle(.plain)
        }

        private func action(
            _ title: LocalizedStringKey,
            _ button: LocalizedStringKey,
            color: Color? = nil,
            _ perform: @escaping () -> Void
        ) -> some View {
            HStack(spacing: 10) {
                Text(title)
                    .font(.system(size: 16.5, weight: .medium))
                    .foregroundStyle(theme.label)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                Button(action: perform) {
                    Text(button)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 15)
                        .frame(minHeight: 34)
                        .glassCapsule(tint: color ?? theme.insulin, strength: 0.9)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.vertical, 8)
            .frame(minHeight: 50)
        }

        /// The sign in front of a row: a symbol or a few letters. Each thing has its own.
        private struct SettingsIcon: View {
            var image: String?
            var text: String?
            let color: Color

            var body: some View {
                if let text {
                    Text(verbatim: text)
                        .font(.system(size: 12, weight: .bold))
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                        .foregroundStyle(color)
                        .frame(width: 31, height: 31)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(color.opacity(0.17)))
                        .accessibilityHidden(true)
                } else {
                    GlassIcon(systemImage: image ?? "gearshape", color: color)
                }
            }
        }

        private func clearEntity(entity: String) {
            CoreDataStack.shared.deleteBatch(entity: entity)
            clear(entity)
        }

        private func clear(_ clear: String) {
            if let edit = state.entities.firstIndex(where: { $0.entity == clear }) {
                state.entities[edit].deleted.toggle()
            }
        }

        private func alert(entity: String) -> Alert {
            Alert(
                title: Text("Are you sure?"),
                message: Text(
                    NSLocalizedString("All records in ", comment: "") + entity +
                        NSLocalizedString(" will be deleted!", comment: "")
                ),
                primaryButton: .destructive(Text("Yes"), action: { clearEntity(entity: entity) }),
                secondaryButton: .cancel()
            )
        }

        private func deleted(_ entity: String) -> Bool {
            state.entities.first(where: { $0.entity == entity && $0.deleted }) != nil
        }

        private var clearView: some View {
            Form {
                Section {
                    List {
                        ForEach(state.entities, id: \.id) { item in
                            HStack {
                                Text(item.entity)
                                Spacer()
                                Button {
                                    entity = item.entity
                                    deletionAlert.toggle()
                                }
                                label: { Image(systemName: "trash") }
                                    .disabled(deleted(item.entity))
                            }
                        }
                    }
                } header: { Text("Delete CoreData database records") }
            }
            .alert(isPresented: $deletionAlert) {
                alert(entity: entity)
            }
        }
    }
}

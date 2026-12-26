import ActivityKit
import AVFoundation
import Combine
import SwiftUI
import Swinject

extension NotificationsConfig {
    struct RootView: BaseView {
        let resolver: Resolver
        @StateObject var state: StateModel
        @State private var currentSoundID: SystemSoundID = 1336
        @State private var isPlay = false
        @State private var currentName: String = ""

        let soundManager = SystemSoundsManager()
        let silent = "Silent"
        let defaultSound = "Default"

        @State private var systemLiveActivitySetting: Bool = { ActivityAuthorizationInfo().areActivitiesEnabled }()

        private var glucoseFormatter: NumberFormatter {
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.maximumFractionDigits = 0
            if state.units == .mmolL {
                formatter.maximumFractionDigits = 1
            }
            formatter.roundingMode = .halfUp
            return formatter
        }

        private var carbsFormatter: NumberFormatter {
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.maximumFractionDigits = 0
            return formatter
        }

        init(resolver: Resolver) {
            self.resolver = resolver
            _state = StateObject(wrappedValue: StateModel(resolver: resolver))
        }

        private func liveActivityFooterText() -> String {
            let footer = "Live activity displays blood glucose live on the lock screen and on the dynamic island (if available)"

            guard systemLiveActivitySetting else {
                return NSLocalizedString(
                    "Live activities are turned OFF in system settings. To enable live activities, go to Settings app -> iAPS -> Turn live Activities ON.\n\n",
                    comment: "footer"
                ) + NSLocalizedString(footer, comment: "Footer")
            }
            return NSLocalizedString(footer, comment: "Footer")
        }

        private func playSound(_ s: String? = nil, _ sStop: SystemSoundID? = nil, _ onCompletion: @escaping () -> Void) {
            guard state.alarmSound != "Silent" else { return }

            if sStop != nil {
                AudioServicesDisposeSystemSoundID(sStop!)
                return
            }
            let path = "/System/Library/Audio/UISounds/" + (s ?? state.alarmSound)
            var theSoundID = SystemSoundID(1336)
            let soundURL = URL(string: path)
            AudioServicesCreateSystemSoundID(soundURL! as CFURL, &theSoundID)
            currentSoundID = theSoundID
            AudioServicesPlaySystemSoundWithCompletion(theSoundID) {
                AudioServicesDisposeSystemSoundID(theSoundID)
                onCompletion()
            }
        }

        private func cut(_ name: String) -> String {
            name
                .replacingOccurrences(of: ".caf", with: "")
                .replacingOccurrences(of: "New/", with: "")
                .replacingOccurrences(of: "Modern/", with: "")
                .replacingOccurrences(of: "nano/", with: "")
                .replacingOccurrences(of: "_", with: " ")
        }

        private func soundView(name: String) -> some View {
            Image(systemName: "playpause.fill")
                .foregroundStyle(.blue)
                .onTapGesture {
                    currentName = name
                    if isPlay {
                        playSound(name, currentSoundID) {
                            isPlay = false
                            currentName = ""
                        }
                    } else {
                        playSound(name) {
                            isPlay = false
                            currentName = ""
                        }
                    }
                    isPlay = true
                }
        }

        private func buttonView(name: String) -> some View {
            HStack(spacing: 20) {
                soundView(name: name)
                Text(cut(name))
            }
        }

        private var silentView: some View {
            Text("Silent").padding(.leading, 46)
        }

        private var defaultView: some View {
            Text("Default").padding(.leading, 46)
        }

        var body: some View {
            GlassForm {
                Section {
                    Toggle("Show glucose on the app badge", isOn: $state.glucoseBadge)
                    Toggle("Always Notify Glucose", isOn: $state.glucoseNotificationsAlways)
                    Toggle("Also add source info", isOn: $state.addSourceInfoToGlucoseNotifications)
                    Toggle("Low", isOn: $state.lowAlert)
                    Toggle("High", isOn: $state.highAlert)
                    Toggle("Ascending", isOn: $state.ascendingAlert)
                    Toggle("Descending", isOn: $state.descendingAlert)
                    Toggle("Carbs required", isOn: $state.carbsRequiredAlert)
                    Toggle("Bolus is not stopped", isOn: $state.bolusStopAlert)
                    Toggle("Also play alert sound", isOn: $state.useAlarmSound)
                } header: { Text("Enable") } footer: {
                    Text("Bolus is not stopped: reminds every 5 minutes until you open iAPS. Only when you have pressed Stop.")
                }

                Section {
                    HStack {
                        Text("Low")
                        Spacer()
                        DecimalTextField("0", value: $state.lowGlucose, formatter: glucoseFormatter)
                        Text(state.units.rawValue).foregroundColor(.secondary)
                    }

                    HStack {
                        Text("High")
                        Spacer()
                        DecimalTextField("0", value: $state.highGlucose, formatter: glucoseFormatter)
                        Text(state.units.rawValue).foregroundColor(.secondary)
                    }

                    HStack {
                        Text("Carbs Required Threshold")
                        Spacer()
                        DecimalTextField("0", value: $state.carbsRequiredThreshold, formatter: carbsFormatter)
                        Text("g").foregroundColor(.secondary)
                    }
                } header: { Text("Thresholds") }

                Section {
                    if !state.useAlarmSound {
                        Text("Disabled").foregroundStyle(.secondary)
                    } else {
                        soundPicker(
                            title: "Hypoglycemia",
                            selection: $state.hypoSound
                        )
                        soundPicker(
                            title: "Hyperglycemia",
                            selection: $state.hyperSound
                        )
                        soundPicker(
                            title: "Rapidly Ascending",
                            selection: $state.ascending
                        )
                        soundPicker(
                            title: "Rapidly Descending",
                            selection: $state.descending
                        )
                        soundPicker(
                            title: "Carbs Required",
                            selection: $state.carbSound
                        )
                        soundPicker(
                            title: "Bolus Failure",
                            selection: $state.bolusFailure
                        )
                        Picker(selection: $state.missingLoops, label: Text("Missing Loops")) {
                            silentView.tag(false)
                            Text("iOS default sound").tag(true)
                        }.pickerStyle(.navigationLink)
                    }
                } header: { Text("Sounds") }

                Section(
                    header: Text("Live Activity"),
                    footer: Text(liveActivityFooterText()),
                    content: {
                        if !systemLiveActivitySetting {
                            Button("Open Settings App") {
                                UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!)
                            }
                        } else {
                            Toggle("Show Live Activity", isOn: $state.useLiveActivity)
                            if state.useLiveActivity {
                                Toggle("Watch: Show Delta", isOn: $state.liveActivityWatchDelta)
                                Toggle("Display Chart", isOn: $state.liveActivityChart)
                                if state.liveActivityChart {
                                    Toggle("Show Predictions", isOn: $state.liveActivityChartShowPredictions)
                                    Toggle("Watch: Show Chart", isOn: $state.liveActivityWatchChart)
                                    if state.liveActivityWatchChart {
                                        Toggle("Watch: Show Eventual", isOn: $state.liveActivityWatchEventual)
                                        if state.liveActivityChartShowPredictions {
                                            Toggle("Watch: Show Predictions", isOn: $state.liveActivityWatchPredictions)
                                        }
                                    }
                                }
                                LiveActivityTransparencyRow(value: $state.liveActivityTransparency)
                            }
                        }
                    }
                ).onReceive(resolver.resolve(LiveActivityBridge.self)!.$systemEnabled, perform: {
                    self.systemLiveActivitySetting = $0
                })
            }
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .navigationBarTitle("Notifications")
            .navigationBarTitleDisplayMode(.automatic)
        }

        private func soundPicker(
            title: String,
            selection: Binding<String>
        ) -> some View {
            Picker(title, selection: selection) {
                silentView.tag(silent)
                defaultView.tag(defaultSound)
                ForEach(soundManager.infos, id: \.self.name) { i in
                    buttonView(name: i.name)
                }
            }
            .pickerStyle(.navigationLink)
        }
    }
}

/// The slider with a small card above it, on a ground like a wallpaper.
private struct LiveActivityTransparencyRow: View {
    @Binding var value: Double
    @State private var shown = 0.4

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            preview
            HStack {
                Text("Transparency")
                Spacer()
                Text(verbatim: "\(Int((shown * 100).rounded()))%")
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .foregroundStyle(.blue)
            }
            // The card on the lock screen follows when the finger is lifted
            Slider(value: $shown, in: 0 ... 1, step: 0.05) { editing in
                if !editing { value = shown }
            }
            .accessibilityLabel(Text("Transparency"))
            HStack {
                Text("solid")
                Spacer()
                Text("transparent")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 6)
        .onAppear { shown = value }
        .onChange(of: value) { shown = value }
    }

    private var preview: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(verbatim: "122").font(.system(size: 34, weight: .bold)).foregroundStyle(.green)
            VStack(spacing: 0) {
                Text(verbatim: "→").font(.system(size: 14, weight: .bold)).foregroundStyle(.green)
                Text(verbatim: "+2").font(.system(size: 13, weight: .semibold))
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                Text(NSLocalizedString("Insulin", comment: "Live activity")).font(.system(size: 11))
                Text(verbatim: "1.2" + NSLocalizedString(" U", comment: "Insulin unit"))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color(red: 0.39, green: 0.61, blue: 1))
            }
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(max(shown - 0.4, 0) * 1.5), radius: 1.5, y: 0.5)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Color.black.opacity(0.92 * (1 - shown))
            }
            .environment(\.colorScheme, .dark)
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(14)
        .background(
            LinearGradient(
                colors: [
                    Color(red: 0.36, green: 0.65, blue: 0.58),
                    Color(red: 0.86, green: 0.70, blue: 0.42),
                    Color(red: 0.27, green: 0.41, blue: 0.71)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityHidden(true)
    }
}

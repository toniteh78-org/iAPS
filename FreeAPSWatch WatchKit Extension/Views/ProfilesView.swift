import SwiftUI

/// The overrides, or the temp targets. Only the triangle starts something, so a scroll can't.
struct ProfilesView: View {
    let isTargets: Bool

    @EnvironmentObject var state: WatchStateModel

    private struct Entry: Identifiable {
        let id: String
        let name: String
        let value: String
        let detail: String
        let until: Date?
        let minutes: Int?
        /// Much more insulin than usual
        var isMore = false

        var isActive: Bool { until.map { $0 > Date() } ?? false }
    }

    private var color: Color { isTargets ? WatchColor.targetButton : WatchColor.profileButton }
    private var numberColor: Color { isTargets ? WatchColor.inRangeNumber : WatchColor.profileNumber }

    private var entries: [Entry] {
        let all = isTargets ? targets : overrides
        return all.filter(\.isActive) + all.filter { !$0.isActive }
    }

    private var overrides: [Entry] {
        state.overrides.map { preset in
            Entry(
                id: preset.id,
                name: preset.name,
                value: preset.percentage.map { "\($0)%" } ?? preset.description,
                detail: preset.target.map { NSLocalizedString("Target", comment: "") + " " + $0 } ?? "",
                until: preset.until,
                minutes: preset.minutes,
                isMore: preset.percentage ?? 100 >= 130
            )
        }
    }

    private var targets: [Entry] {
        state.tempTargets.map { preset in
            Entry(
                id: preset.id,
                name: preset.name,
                value: preset.value ?? "",
                detail: preset.value == nil ? preset.description : "",
                until: preset.until,
                minutes: preset.minutes
            )
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 5) {
                if entries.isEmpty {
                    note(LocalizedStringKey(isTargets ? "Set temp targets presets on iPhone first" : "Set override presets on iPhone first"))
                }
                ForEach(entries) { row($0) }

                // As before also for what is not in the list, e.g. a target entered by hand
                if isTargets {
                    cancel("Cancel Temp Target") { state.enactTempTarget(id: "cancel") }
                } else {
                    cancel("Cancel Override") { state.enactOverride(id: "cancel") }
                }
            }
            .padding(.horizontal, 2)
        }
        .navigationTitle { Text(LocalizedStringKey(isTargets ? "Target" : "Profile")).foregroundColor(numberColor) }
        .containerBackground(for: .navigation) { WatchPage(color: color, strength: 0.6) }
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundColor(WatchColor.label)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
    }

    private func row(_ entry: Entry) -> some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.name)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                let text = subtitle(entry)
                if !text.isEmpty {
                    Text(text)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(entry.isActive ? .white : WatchColor.label)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                }
            }
            Spacer(minLength: 0)
            Text(entry.value)
                .font(.system(size: 20, weight: .bold))
                .monospacedDigit()
                .foregroundColor(entry.isActive ? .white : entry.isMore ? WatchColor.lowNumber : numberColor)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .layoutPriority(1)
            Button {
                WKInterfaceDevice.current().play(.click)
                let id = entry.isActive ? "cancel" : entry.id
                if isTargets {
                    state.enactTempTarget(id: id)
                } else {
                    state.enactOverride(id: id)
                }
            } label: {
                Image(systemName: entry.isActive ? "stop.fill" : "play.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 36, height: 36)
                    .watchCapsule(tint: entry.isActive ? WatchColor.low : color, strength: entry.isActive ? 0.85 : 1)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text((entry.isActive ? NSLocalizedString("Stop", comment: "") + " " : "") + entry.name))
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, minHeight: 50)
        .watchGlass(17, tint: entry.isActive ? color : .white, strength: entry.isActive ? 0.6 : 0.09)
    }

    /// The time, and for an override also its target
    private func subtitle(_ entry: Entry) -> String {
        var time = ""
        if entry.isActive, let until = entry.until {
            let left = until.timeIntervalSince(state.timerDate)
            time = left > 48 * 3600 ? "> 48h" : NSLocalizedString("left", comment: "Watch, time that is left") + " " +
                WatchFormat.duration(left)
        } else if let minutes = entry.minutes {
            if minutes > 0 {
                time = WatchFormat.duration(Double(minutes) * 60)
            } else if !isTargets {
                time = NSLocalizedString("no end", comment: "Watch, override without an end")
            }
        }
        return [entry.detail, time].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func cancel(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button {
            WKInterfaceDevice.current().play(.click)
            action()
        } label: {
            Text(title)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 38)
                .watchCapsule()
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

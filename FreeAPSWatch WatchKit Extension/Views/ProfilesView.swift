import SwiftUI

/// Overrides and temp targets in one list. Only the triangle starts something, so a scroll can't.
struct ProfilesView: View {
    @EnvironmentObject var state: WatchStateModel

    fileprivate struct Entry: Identifiable {
        let id: String
        let name: String
        let detail: String
        let until: Date?
        let minutes: Int?
        let isTarget: Bool

        var isActive: Bool { until.map { $0 > Date() } ?? false }
    }

    private var overrides: [Entry] {
        state.overrides.map {
            Entry(
                id: $0.id,
                name: $0.name,
                detail: $0.description,
                until: $0.until,
                minutes: $0.minutes,
                isTarget: false
            )
        }
    }

    private var targets: [Entry] {
        state.tempTargets.map {
            Entry(id: $0.id, name: $0.name, detail: $0.description, until: $0.until, minutes: nil, isTarget: true)
        }
    }

    /// The kind chosen in the watch settings on the iPhone comes first
    private var entries: [Entry] {
        let all = state.profilesOrTempTargets ? targets + overrides : overrides + targets
        return all.filter(\.isActive) + all.filter { !$0.isActive }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 5) {
                if state.overrides.isEmpty {
                    note("Set override presets on iPhone first")
                }
                if state.tempTargets.isEmpty {
                    note("Set temp targets presets on iPhone first")
                }
                ForEach(entries, id: \.key) { row($0) }

                // As before also for what is not in the list, e.g. a target entered by hand
                cancel("Cancel Override") { state.enactOverride(id: "cancel") }
                cancel("Cancel Temp Target") { state.enactTempTarget(id: "cancel") }
            }
            .padding(.horizontal, 2)
        }
        .navigationTitle(Text("Profile"))
        .containerBackground(for: .navigation) { WatchPage(color: WatchColor.profile) }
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
                Text(entry.name).font(.system(size: 16, weight: .semibold)).foregroundColor(.white)
                Text(subtitle(entry))
                    .font(.system(size: 12))
                    .foregroundColor(entry.isActive ? .white.opacity(0.85) : WatchColor.label)
            }
            .lineLimit(2)
            .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            Button {
                WKInterfaceDevice.current().play(.click)
                let id = entry.isActive ? "cancel" : entry.id
                if entry.isTarget {
                    state.enactTempTarget(id: id)
                } else {
                    state.enactOverride(id: id)
                }
            } label: {
                Image(systemName: entry.isActive ? "stop.fill" : "play.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(entry.isActive ? .white : WatchColor.profile)
                    .frame(width: 36, height: 36)
                    .background { Circle().fill(Color.white.opacity(entry.isActive ? 0.25 : 0.06)) }
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(entry.name))
        }
        .padding(.leading, 10)
        .padding(.trailing, 5)
        .frame(maxWidth: .infinity, minHeight: 46)
        .watchGlass(16, tint: entry.isActive ? WatchColor.profile : .white, strength: entry.isActive ? 0.6 : 0.09)
    }

    private func subtitle(_ entry: Entry) -> String {
        if entry.isActive, let until = entry.until {
            let left = until.timeIntervalSince(state.timerDate)
            let time = left > 48 * 3600 ? "> 48h" : NSLocalizedString("left", comment: "Watch, time that is left") + " " +
                WatchFormat.duration(left)
            return entry.detail.isEmpty || entry.isTarget ? time : entry.detail + " · " + time
        }
        guard let minutes = entry.minutes else { return entry.detail }
        let time = minutes > 0 ? WatchFormat.duration(Double(minutes) * 60) :
            NSLocalizedString("no end", comment: "Watch, override without an end")
        return entry.detail.isEmpty ? time : entry.detail + " · " + time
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

private extension ProfilesView.Entry {
    /// An override and a temp target could have the same id
    var key: String { (isTarget ? "t" : "o") + id }
}

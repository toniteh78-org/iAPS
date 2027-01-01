import SwiftUI

/// The connection to the pump: now, by days and by weeks. Opens from "Loops today". It only shows, nothing is sent.
struct PumpLinkSheet: View {
    private enum Period: Int, CaseIterable {
        case today
        case week
        case month
        case all

        var title: String {
            switch self {
            case .today: return NSLocalizedString("Today", comment: "")
            case .week: return NSLocalizedString("7 days", comment: "Connection to the pump, period")
            case .month: return NSLocalizedString("30 days", comment: "Connection to the pump, period")
            case .all: return NSLocalizedString("Everything", comment: "Connection to the pump, period")
            }
        }
    }

    private struct Week: Identifiable {
        let id: Date
        let days: [PumpLinkDay]

        var lost: Double { Double(days.map(\.lost).reduce(0, +)) / Double(max(days.count, 1)) }
        var saved: Double { Double(days.map(\.saved).reduce(0, +)) / Double(max(days.count, 1)) }
    }

    @State private var period = Period.today
    @State private var byWeeks = false
    @State private var days: [PumpLinkDay] = []
    @State private var opened: PumpLinkDay?
    /// The lost loops of a day from before build 57, which iAPS itself has kept
    @State private var earlier: [FailedLoop] = []

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    var body: some View {
        let theme = AppTheme(palette, colorScheme)

        VStack(spacing: 0) {
            if let opened {
                GlassHeader(title: LocalizedStringKey(longName(opened))) {
                    GlassPill(title: "Back") { self.opened = nil }
                } trailing: {
                    EmptyView()
                }
            } else {
                GlassHeader(title: "Connection to the pump") {
                    EmptyView()
                } trailing: {
                    GlassPill(title: "Done") { dismiss() }
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let opened {
                        dayView(opened, theme)
                    } else {
                        periods(theme)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 30)
            }
        }
        .background { GlassPage(kind: .home) }
        .presentationDragIndicator(.visible)
        .task {
            while !Task.isCancelled {
                PumpLink.shared.days { days = $0 }
                try? await Task.sleep(nanoseconds: 10_000_000_000)
            }
        }
    }

    // MARK: The periods

    @ViewBuilder private func periods(_ theme: AppTheme) -> some View {
        GlassSegments(items: Period.allCases.map { (value: $0, title: $0.title) }, selection: period, height: 34) { period = $0 }
        switch period {
        case .today:
            TimelineView(.periodic(from: .now, by: 1)) { context in now(context.date, theme) }
            today(theme)
        case .week:
            byDays(Array(days.prefix(7)), isLabelled: true, theme)
        case .month,
             .all:
            let shown = period == .month ? Array(days.prefix(30)) : days
            GlassSegments(
                items: [
                    (value: false, title: NSLocalizedString("By days", comment: "Connection to the pump")),
                    (value: true, title: NSLocalizedString("By weeks", comment: "Connection to the pump"))
                ],
                selection: byWeeks,
                height: 34
            ) { byWeeks = $0 }
            if byWeeks {
                weeks(shown, theme)
                held(shown, theme)
            } else {
                byDays(shown, isLabelled: false, theme)
            }
        }
    }

    // MARK: Now

    private func now(_ date: Date, _ theme: AppTheme) -> some View {
        let status = PumpLink.shared.status?()
        let live = PumpLink.shared.live
        let isConnected = status?.isConnected ?? false
        let since = isConnected ? live.since : nil

        return VStack(spacing: 0) {
            HStack(spacing: 9) {
                Circle().fill(isConnected ? theme.inRange : theme.secondary).frame(width: 11, height: 11)
                Text(verbatim: NSLocalizedString(isConnected ? "Pump connected" : "Pump not connected", comment: ""))
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(theme.label)
                Spacer(minLength: 12)
                if let since {
                    Text(verbatim: format("for %@", duration(date.timeIntervalSince(since))))
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(theme.inRangeText)
                }
            }
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(minHeight: 44)
            line(theme)
            row("Last answer", live.lastAnswer.map { format("%@ ago", duration(date.timeIntervalSince($0))) } ?? "–", theme)
            line(theme)
            row("Speed", speedText(live.speed), theme, color(speed: live.speed, theme))
            line(theme)
            // Together, so the card stays within ten views
            Group {
                row(
                    "Signal strength",
                    strengthText(isConnected ? live.strength : nil),
                    theme,
                    color(strength: isConnected ? live.strength : nil, theme)
                )
                line(theme)
            }
            row("Buttons of the pump", buttonsText(status, date), theme, isConnected ? theme.highText : theme.inRangeText)
            line(theme)
            row("Held connection", NSLocalizedString(status?.isHeld == true ? "held on" : "held off", comment: ""), theme)
        }
        .padding(.horizontal, 16)
        .glassCard(22)
    }

    private func buttonsText(_ status: PumpLinkStatus?, _ date: Date) -> String {
        if status?.isConnected == true { return NSLocalizedString("locked", comment: "Buttons of the pump") }
        if status?.isHeld == true, let until = status?.releasedUntil, until > date {
            return format("free until %@", until.formatted(date: .omitted, time: .shortened))
        }
        return NSLocalizedString("free", comment: "Buttons of the pump")
    }

    private func speedText(_ speed: Double?) -> String {
        guard let speed else { return "–" }
        let name = NSLocalizedString(speed > PumpLinkDay.slow ? "slow" : "good", comment: "Speed of the connection")
        return name + ", " + number(speed) + " " + NSLocalizedString("sec", comment: "Short form for seconds")
    }

    private func strengthText(_ strength: Int?) -> String {
        guard let strength else { return "–" }
        let name: String
        if strength >= PumpLinkDay.goodSignal {
            name = NSLocalizedString("good", comment: "Speed of the connection")
        } else if strength >= PumpLinkDay.weakSignal {
            name = NSLocalizedString("medium signal", comment: "Signal strength of the pump")
        } else {
            name = NSLocalizedString("weak signal", comment: "Signal strength of the pump")
        }
        return name + ", " + dBm(strength)
    }

    private func dBm(_ strength: Int) -> String { "\(strength) dBm" }

    private func color(strength: Int?, _ theme: AppTheme) -> Color {
        guard let strength else { return theme.secondary }
        if strength >= PumpLinkDay.goodSignal { return theme.inRangeText }
        return strength >= PumpLinkDay.weakSignal ? theme.label : theme.highText
    }

    @ViewBuilder private func today(_ theme: AppTheme) -> some View {
        let day = days.first { $0.id == PumpLink.id(of: Date()) } ?? PumpLinkDay(id: PumpLink.id(of: Date()))
        totals(day, theme)
        if !day.events.isEmpty {
            title("Last events", theme)
            events(Array(day.events.suffix(12).reversed()), theme)
        }
    }

    private func totals(_ day: PumpLinkDay, _ theme: AppTheme) -> some View {
        HStack(spacing: 8) {
            total(day.total, "loops", theme.label, theme)
            total(day.saved, "saved", theme.inRangeText, theme)
            total(day.lost, "lost", day.isGood ? theme.inRangeText : theme.highText, theme)
        }
    }

    private func total(_ value: Int, _ name: String, _ color: Color, _ theme: AppTheme) -> some View {
        VStack(spacing: 2) {
            Text(verbatim: String(value)).font(.system(size: 24, weight: .bold)).foregroundStyle(color)
            Text(verbatim: NSLocalizedString("link " + name, comment: "Number of loops"))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(theme.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, minHeight: 64)
        .glassCard(16)
    }

    private func events(_ list: [PumpLinkDay.Event], _ theme: AppTheme) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(list) { event in
                HStack(spacing: 14) {
                    time(event.at, theme)
                    Text(verbatim: text(event))
                        .font(.system(size: 15.5, weight: .medium))
                        .foregroundStyle(color(event, theme))
                    Spacer(minLength: 0)
                    if let strength = event.strength {
                        Text(verbatim: dBm(strength))
                            .font(.system(size: 13, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(color(strength: strength, theme))
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(minHeight: 44)
                if event.id != list.last?.id { line(theme) }
            }
        }
        .padding(.horizontal, 16)
        .glassCard(22)
    }

    private func time(_ date: Date, _ theme: AppTheme) -> some View {
        Text(date, format: .dateTime.hour(.twoDigits(amPM: .abbreviated)).minute(.twoDigits))
            .font(.system(size: 16, weight: .bold))
            .monospacedDigit()
            .foregroundStyle(theme.label)
    }

    private func text(_ event: PumpLinkDay.Event) -> String {
        switch event.kind {
        case .saved:
            return format("saved after %@", duration(event.seconds ?? 0))
        case .dropped:
            guard let seconds = event.seconds else { return NSLocalizedString("connection dropped", comment: "") }
            return format("dropped, was open for %@", duration(seconds))
        case .silent:
            guard let seconds = event.seconds else { return NSLocalizedString("no answer, closed", comment: "") }
            return format("no answer, was open for %@", duration(seconds))
        case .missed:
            return NSLocalizedString("signal missed, connection kept", comment: "Connection to the pump")
        case .lost:
            let reason = event.reason.flatMap { FailedLoop.Reason(rawValue: $0) } ?? .noConnection
            return NSLocalizedString("lost loop", comment: "One loop") + ", " + reason.text.lowercased()
        }
    }

    private func color(_ event: PumpLinkDay.Event, _ theme: AppTheme) -> Color {
        switch event.kind {
        case .saved: return theme.inRangeText
        case .dropped,
             .silent: return theme.label
        case .missed: return theme.inRangeText
        case .lost: return theme.highText
        }
    }

    // MARK: Days

    @ViewBuilder private func byDays(_ shown: [PumpLinkDay], isLabelled: Bool, _ theme: AppTheme) -> some View {
        if !shown.isEmpty {
            // More bars than that are too thin to be seen
            chart(Array(shown.prefix(30).reversed()), isLabelled: isLabelled, theme)
            table(shown, theme)
        }
    }

    private func chart(_ shown: [PumpLinkDay], isLabelled: Bool, _ theme: AppTheme) -> some View {
        let height: CGFloat = 74
        let most = CGFloat(max(shown.map(\.lost).max() ?? 0, PumpLinkDay.goal + 2))

        return VStack(alignment: .leading, spacing: 8) {
            Text("Lost loops a day, the goal is at most 5")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(theme.secondary)
            ZStack(alignment: .bottom) {
                Rectangle()
                    .fill(theme.secondary.opacity(0.6))
                    .frame(height: 1)
                    .offset(y: -height * CGFloat(PumpLinkDay.goal) / most)
                HStack(alignment: .bottom, spacing: isLabelled ? 8 : 3) {
                    ForEach(shown) { day in
                        VStack(spacing: 3) {
                            if isLabelled {
                                Text(verbatim: String(day.lost))
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(day.isGood ? theme.inRangeText : theme.highText)
                            }
                            RoundedRectangle(cornerRadius: isLabelled ? 5 : 2, style: .continuous)
                                .fill(day.isGood ? theme.inRange : theme.high)
                                .frame(height: max(height * CGFloat(day.lost) / most, 3))
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(height: height + (isLabelled ? 20 : 2), alignment: .bottom)
            if isLabelled {
                HStack(spacing: 8) {
                    ForEach(shown) { day in
                        Text(verbatim: String(Int(day.id.suffix(2)) ?? 0))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(theme.secondary)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .padding(16)
        .glassCard(22)
    }

    private func table(_ shown: [PumpLinkDay], _ theme: AppTheme) -> some View {
        LazyVStack(spacing: 0) {
            HStack(spacing: 6) {
                Text("Day").frame(maxWidth: .infinity, alignment: .leading)
                Text("Lost short").frame(width: 58, alignment: .trailing)
                Text("Saved short").frame(width: 52, alignment: .trailing)
                Text(verbatim: "%").frame(width: 46, alignment: .trailing)
                Text("Speed").frame(width: 64, alignment: .trailing)
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(theme.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(minHeight: 34)
            ForEach(shown) { day in
                line(theme)
                Button { open(day) } label: {
                    HStack(spacing: 6) {
                        Text(verbatim: shortName(day))
                            .fontWeight(.bold)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(verbatim: String(day.lost))
                            .fontWeight(.bold)
                            .foregroundStyle(day.isGood ? theme.inRangeText : theme.highText)
                            .frame(width: 58, alignment: .trailing)
                        Text(verbatim: String(day.saved)).frame(width: 52, alignment: .trailing)
                        // Rounded down, or a day with a lost loop could say 100
                        Text(verbatim: String(Int(day.percent))).frame(width: 46, alignment: .trailing)
                        Text(verbatim: day.speed.map(number) ?? "–")
                            .foregroundStyle(color(speed: day.speed, theme, neutral: theme.label))
                            .frame(width: 64, alignment: .trailing)
                    }
                    .font(.system(size: 15.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(theme.label)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(minHeight: 42)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .glassCard(22)
    }

    private func open(_ day: PumpLinkDay) {
        earlier = []
        if day.counted != nil, let start = PumpLink.date(of: day.id),
           let end = Calendar.current.date(byAdding: .day, value: 1, to: start)
        {
            earlier = FailedLoop.from(CoreDataStorage().fetchLoopStats(interval: start as NSDate))
                .filter { $0.date < end && $0.reason.isPump }
        }
        opened = day
    }

    // MARK: Weeks

    private func weeks(_ shown: [PumpLinkDay], _ theme: AppTheme) -> some View {
        let list = weeks(of: shown)
        let most = max(list.map(\.lost).max() ?? 0, Double(PumpLinkDay.goal * 2))

        return VStack(alignment: .leading, spacing: 10) {
            Text("Average a day")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(theme.secondary)
            ForEach(list) { week in
                let isGood = week.lost <= Double(PumpLinkDay.goal)
                HStack {
                    Text(verbatim: name(week)).font(.system(size: 16, weight: .bold)).foregroundStyle(theme.label)
                    Spacer(minLength: 12)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(verbatim: format("%@ lost", number(week.lost)))
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(isGood ? theme.inRangeText : theme.highText)
                        Text(verbatim: format("%@ saved", number(week.saved)))
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(theme.secondary)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                GlassBar(fraction: week.lost / most, color: isGood ? theme.inRange : theme.high, height: 10)
                if week.id != list.last?.id { line(theme) }
            }
        }
        .padding(16)
        .glassCard(22)
    }

    /// Oldest first. Today is not over yet, so it does not count.
    private func weeks(of shown: [PumpLinkDay]) -> [Week] {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = .current
        let today = PumpLink.id(of: Date())
        let found = Dictionary(grouping: shown.filter { $0.id != today && $0.total > 0 }) { day -> Date in
            guard let date = PumpLink.date(of: day.id) else { return .distantPast }
            return calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? date
        }
        return found.map { Week(id: $0.key, days: $0.value.sorted { $0.id < $1.id }) }.sorted { $0.id < $1.id }
    }

    private func held(_ shown: [PumpLinkDay], _ theme: AppTheme) -> some View {
        let today = PumpLink.id(of: Date())
        let over = shown.filter { $0.id != today && $0.total > 0 }

        return VStack(alignment: .leading, spacing: 0) {
            Text("Held connection")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(theme.secondary)
                .frame(minHeight: 34)
            row("Days without it", heldText(over.filter { !$0.isHeld }), theme)
            line(theme)
            row("Days with it", heldText(over.filter { $0.isHeld }), theme)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
        .glassCard(22)
    }

    private func heldText(_ list: [PumpLinkDay]) -> String {
        guard !list.isEmpty else { return NSLocalizedString("none yet", comment: "Days with the held connection") }
        let average = Double(list.map(\.lost).reduce(0, +)) / Double(list.count)
        return String(list.count) + " · " + format("%@ lost a day", number(average))
    }

    // MARK: One day

    @ViewBuilder private func dayView(_ day: PumpLinkDay, _ theme: AppTheme) -> some View {
        totals(day, theme)
        if day.counted == nil {
            hours(day, theme)
            if !day.events.isEmpty { events(day.events, theme) }
        } else {
            Text("Counted from the log files: this day has no speed by hours and no times of the saved loops.")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(theme.secondary)
                .padding(.horizontal, 16)
            if !earlier.isEmpty {
                events(
                    earlier.map { PumpLinkDay.Event(at: $0.date, kind: .lost, reason: $0.reason.rawValue) },
                    theme
                )
            }
        }
        if let build = day.build {
            Text(verbatim: "Build " + build)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(theme.secondary)
                .padding(.leading, 16)
        }
    }

    private func hours(_ day: PumpLinkDay, _ theme: AppTheme) -> some View {
        let height: CGFloat = 58
        let speeds = (0 ..< 24).map { day.speed(hour: $0) }
        let most = max(speeds.compactMap { $0 }.max() ?? 0, 7)

        return VStack(alignment: .leading, spacing: 8) {
            Text("Speed by hours, lower is better")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(theme.secondary)
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0 ..< 24, id: \.self) { hour in
                    let speed = speeds[hour]
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(speed == nil ? theme.track : (speed ?? 0) > PumpLinkDay.slow ? theme.high : theme.inRange)
                        .frame(height: max(height * CGFloat((speed ?? 0) / most), 2))
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: height, alignment: .bottom)
            HStack {
                ForEach([0, 6, 12, 18, 24], id: \.self) { hour in
                    Text(verbatim: String(hour))
                    if hour < 24 { Spacer(minLength: 0) }
                }
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(theme.secondary)
        }
        .padding(16)
        .glassCard(22)
    }

    // MARK: Small parts

    private func row(_ title: LocalizedStringKey, _ value: String, _ theme: AppTheme, _ color: Color? = nil) -> some View {
        HStack {
            Text(title).font(.system(size: 16, weight: .medium)).foregroundStyle(theme.label)
            Spacer(minLength: 12)
            Text(verbatim: value)
                .font(.system(size: 16, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(color ?? theme.label)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(minHeight: 44)
    }

    private func title(_ text: LocalizedStringKey, _ theme: AppTheme) -> some View {
        Text(text)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(theme.secondary)
            .padding(.leading, 16)
            .padding(.top, 8)
    }

    private func line(_ theme: AppTheme) -> some View {
        Rectangle().fill(theme.line.opacity(0.5)).frame(height: 0.5)
    }

    private func color(speed: Double?, _ theme: AppTheme, neutral: Color? = nil) -> Color {
        guard let speed else { return theme.secondary }
        return speed > PumpLinkDay.slow ? theme.highText : neutral ?? theme.inRangeText
    }

    private func format(_ key: String, _ value: String) -> String {
        String(format: NSLocalizedString(key, comment: "Connection to the pump"), value)
    }

    private func number(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1))) }

    /// 9 sec, 2 min 10 sec, 3 h 05 min
    private func duration(_ time: TimeInterval) -> String {
        let seconds = max(Int(time), 0)
        let min = NSLocalizedString("min", comment: "Short form for minutes")
        let sec = NSLocalizedString("sec", comment: "Short form for seconds")
        if seconds < 60 { return "\(seconds) " + sec }
        if seconds < 3600 { return "\(seconds / 60) " + min + " \(seconds % 60) " + sec }
        return "\(seconds / 3600) " + NSLocalizedString("h", comment: "") + " \(seconds / 60 % 60) " + min
    }

    private func shortName(_ day: PumpLinkDay) -> String {
        guard let date = PumpLink.date(of: day.id) else { return day.id }
        return date.formatted(.dateTime.day().month(.twoDigits))
    }

    private func longName(_ day: PumpLinkDay) -> String {
        guard let date = PumpLink.date(of: day.id) else { return day.id }
        return date.formatted(.dateTime.day().month(.wide))
    }

    private func name(_ week: Week) -> String {
        guard let first = week.days.first, let last = week.days.last, first.id != last.id else {
            return week.days.first.map(shortName) ?? ""
        }
        return shortName(first) + " – " + shortName(last)
    }
}

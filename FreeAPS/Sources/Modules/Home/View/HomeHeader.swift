import CoreData
import SwiftUI

// The top of the home screen: the loop, the glucose drop, the sensor and the four tiles.

enum HomeFormat {
    static func number(_ digits: Int, sign: Bool = false, minimum: Int = 0) -> NumberFormatter {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = digits
        formatter.minimumFractionDigits = minimum
        formatter.roundingMode = .halfUp
        if sign { formatter.positivePrefix = formatter.plusSign }
        return formatter
    }

    static let whole = number(0)
    static let one = number(1)
    static let two = number(2)
    static let signedOne = number(1, sign: true)
    static let signedWhole = number(0, sign: true)
    static let mmol = number(1, minimum: 1)
    static let signedMmol = number(1, sign: true, minimum: 1)

    static func text(_ value: Decimal, _ formatter: NumberFormatter) -> String {
        formatter.string(from: value as NSNumber) ?? "?"
    }
}

/// The age of the last loop with its colour. The view has its own clock: a date from the state stands still
/// in the background while loops go on, and the minutes became negative.
struct HomeLoopStatus: View {
    let suggestion: Suggestion?
    let enactedSuggestion: Suggestion?
    let closedLoop: Bool
    let isLooping: Bool
    let lastLoopDate: Date
    let manualTempBasal: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    private static let lag: TimeInterval = 30

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { timeline in
            let now = max(timeline.date, lastLoopDate)
            HStack(spacing: 6) {
                HomeLoopMark(color: color(now), isLooping: closedLoop && isLooping, lastLoopDate: lastLoopDate)
                    .padding(.leading, -3)
                Text(text(now))
                    .font(.system(size: 15, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(AppTheme(palette, colorScheme).label)
                    .lineLimit(1)
            }
        }
    }

    private func text(_ now: Date) -> String {
        guard closedLoop else { return NSLocalizedString("Open", comment: "The loop is open") }
        let minutes = Int((now.timeIntervalSince(lastLoopDate) - Self.lag) / 60) + 1
        guard actualSuggestion?.timestamp != nil, minutes <= 999 else { return "--" }
        return "\(minutes) " + NSLocalizedString("min", comment: "Short form for minutes")
    }

    private func color(_ now: Date) -> Color {
        let theme = AppTheme(palette, colorScheme)
        guard actualSuggestion?.timestamp != nil else { return .loopGray }
        guard !manualTempBasal else { return .loopManualTemp }
        let delta = now.timeIntervalSince(lastLoopDate) - Self.lag
        if delta <= 8 * 60 {
            return actualSuggestion?.deliverAt != nil ? theme.inRange : theme.high
        }
        return delta <= 12 * 60 ? theme.high : theme.low
    }

    private var actualSuggestion: Suggestion? {
        if closedLoop, enactedSuggestion?.recieved == true {
            return enactedSuggestion ?? suggestion
        }
        return suggestion
    }
}

/// The dot of the loop. While a loop runs, an arc goes around it. It ends with a check mark only when the loop has
/// succeeded, otherwise the arc fades and the dot stays. Always the same width, so the pill does not jump.
private struct HomeLoopMark: View {
    let color: Color
    let isLooping: Bool
    let lastLoopDate: Date

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var started: Date?
    @State private var ended: Date?
    @State private var succeeded: Date?

    /// The success is told a moment after the end
    private static let closing: TimeInterval = 0.3
    private static let checked: TimeInterval = 1.2

    var body: some View {
        ZStack {
            if let started {
                TimelineView(.animation) { timeline in
                    drawing(started, timeline.date)
                }
            } else {
                dot(11)
            }
        }
        .frame(width: 18, height: 18)
        .onChange(of: isLooping, initial: true) { _, isRunning in
            if isRunning {
                started = Date()
                ended = nil
                succeeded = nil
            } else if started != nil, ended == nil {
                ended = Date()
            }
        }
        .onChange(of: lastLoopDate) {
            guard started != nil, succeeded == nil else { return }
            let now = Date()
            succeeded = now
            if ended == nil { ended = now }
        }
        .task(id: ended) {
            guard ended != nil else { return }
            try? await Task.sleep(for: .seconds(Self.closing))
            if succeeded != nil { try? await Task.sleep(for: .seconds(Self.checked)) }
            guard !Task.isCancelled else { return }
            started = nil
        }
    }

    @ViewBuilder private func drawing(_ started: Date, _ now: Date) -> some View {
        let sinceSuccess = succeeded.map { now.timeIntervalSince($0) - Self.closing } ?? -1
        if sinceSuccess >= 0 {
            check(sinceSuccess)
        } else {
            arc(now.timeIntervalSince(started), end: ended.map { now.timeIntervalSince($0) / Self.closing } ?? 0)
        }
    }

    private func arc(_ time: TimeInterval, end: Double) -> some View {
        let last = Self.smooth(end)
        let shown = Self.smooth(time * 3) * (succeeded == nil ? 1 - last : 1)
        let length = reduceMotion ? 0.36 : 0.3 + 0.12 * sin(time * 3)
        let closed = succeeded == nil ? length : length * (1 - last) + last
        let turn = reduceMotion ? 0 : time * 330
        return ZStack {
            dot(11 - 3.4 * shown)
            Circle().stroke(color.opacity(0.18 * shown), lineWidth: 2.4)
                .frame(width: 16, height: 16)
            Circle().trim(from: 0, to: closed)
                .stroke(color.opacity(shown), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                .frame(width: 16, height: 16)
                .rotationEffect(.degrees(turn))
        }
    }

    private func check(_ time: TimeInterval) -> some View {
        // Goes back to the dot at the end
        let back = Self.smooth((time - Self.checked + 0.2) * 5)
        let size = 11 + 6 * Self.smooth(time * 5) * (1 - back)
        return ZStack {
            dot(size)
            HomeLoopCheck().trim(from: 0, to: min(max(time * 4 - 0.4, 0), 1))
                .stroke(Color.white, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                .opacity(1 - back)
        }
    }

    private func dot(_ size: Double) -> some View {
        Circle().fill(color).frame(width: size, height: size)
    }

    private static func smooth(_ value: Double) -> Double {
        let x = min(max(value, 0), 1)
        return x * x * (3 - 2 * x)
    }
}

private struct HomeLoopCheck: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.midX - 3.6, y: rect.midY + 0.2))
            path.addLine(to: CGPoint(x: rect.midX - 1, y: rect.midY + 2.8))
            path.addLine(to: CGPoint(x: rect.midX + 3.8, y: rect.midY - 2.4))
        }
    }
}

/// How the glucose is written and coloured, the same in the drop and in the small header.
struct HomeGlucose {
    let reading: BloodGlucose?
    let delta: Int?
    let units: GlucoseUnits
    let low: Decimal
    let high: Decimal
    let alarm: GlucoseAlarm?
    let alwaysUseColors: Bool
    let displayDelta: Bool

    var text: String {
        guard let value = reading?.unfiltered else { return "--" }
        return units == .mmolL ?
            HomeFormat.text(value.asMmolL, HomeFormat.mmol) : HomeFormat.text(value, HomeFormat.whole)
    }

    var deltaText: String? {
        guard displayDelta, let delta, !(units == .mmolL && abs(delta) <= 1) else { return nil }
        return units == .mmolL ?
            HomeFormat.text(delta.asMmolL, HomeFormat.signedMmol) :
            HomeFormat.text(Decimal(delta), HomeFormat.signedWhole)
    }

    func color(_ theme: AppTheme) -> Color {
        guard alwaysUseColors else { return alarm == nil ? theme.label : theme.low }
        guard let value = reading?.glucose, low < high else { return theme.label }
        if Decimal(value) < low { return theme.low }
        return Decimal(value) < high ? theme.inRange : theme.high
    }

    /// 0 is up, 90 is flat, 180 is down
    var degrees: Double {
        switch reading?.direction {
        case .doubleUp,
             .singleUp,
             .tripleUp:
            return 0
        case .fortyFiveUp:
            return 45
        case .fortyFiveDown:
            return 135
        case .doubleDown,
             .singleDown,
             .tripleDown:
            return 180
        default:
            return 90
        }
    }
}

struct HomeGlucoseAge: View {
    let date: Date

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { timeline in
            let theme = AppTheme(palette, colorScheme)
            let minutes = max(timeline.date.timeIntervalSince(date) / 60, 0)
            Text(
                minutes <= 1 ? NSLocalizedString("Now", comment: "") :
                    HomeFormat.text(Decimal(minutes), HomeFormat.whole) + " " +
                    NSLocalizedString("min", comment: "Short form for minutes")
            )
            .foregroundStyle(minutes > 12 ? theme.lowText : theme.secondary)
        }
    }
}

struct HomeDrop: View {
    let glucose: HomeGlucose

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    var body: some View {
        let theme = AppTheme(palette, colorScheme)
        let color = glucose.color(theme)
        let ground = theme.dark ? Color(white: 0.17) : Color.white

        ZStack {
            DropShape()
                .fill(ground)
                .overlay { DropShape().stroke(Color.white.opacity(theme.dark ? 0.25 : 0.9), lineWidth: 1) }
                .frame(width: 108, height: 108)
                .rotationEffect(.degrees(glucose.degrees))
                .animation(.bouncy(duration: 1, extraBounce: 0.2), value: glucose.degrees)
                .shadow(color: .black.opacity(theme.dark ? 0.45 : 0.16), radius: 6, y: 3)
                // One finished picture, so the shadow is not computed again while scrolling
                .padding(18)
                .drawingGroup()
                .padding(-18)

            Circle()
                .stroke(color.opacity(0.32), lineWidth: 3)
                .frame(width: 96, height: 96)

            VStack(spacing: 0) {
                Text(glucose.text)
                    .font(.system(size: 42, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .contentTransition(.numericText())
                    .animation(.spring(response: 0.4, dampingFraction: 0.7), value: glucose.text)
                    .frame(maxWidth: 86)
                if let reading = glucose.reading {
                    HomeGlucoseAge(date: reading.dateString)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                }
            }
        }
        .contentShape(Circle())
    }
}

/// A circle with a tip at the top
private struct DropShape: Shape {
    func path(in rect: CGRect) -> Path {
        let radius = min(rect.width, rect.height) / 2
        let center = CGPoint(x: rect.midX, y: rect.midY)
        // where the sides of the tip leave the circle
        let angle = 26.0 * Double.pi / 180
        let side = CGSize(width: radius * CGFloat(sin(angle)), height: radius * CGFloat(cos(angle)))
        return Path { path in
            path.move(to: CGPoint(x: center.x + side.width, y: center.y - side.height))
            path.addArc(
                center: center,
                radius: radius,
                startAngle: .degrees(-90 + 26),
                endAngle: .degrees(-90 - 26 + 360),
                clockwise: false
            )
            path.addQuadCurve(
                to: CGPoint(x: center.x + side.width, y: center.y - side.height),
                control: CGPoint(x: center.x, y: center.y - radius * 1.46)
            )
            path.closeSubpath()
        }
    }
}

/// The age of the sensor or the time which is left, as chosen in the settings.
struct HomeSensorPill: View {
    let start: Date
    let sensorDays: Double
    let displayExpiration: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    private static func formatter(_ units: NSCalendar.Unit, _ style: DateComponentsFormatter.UnitsStyle) -> DateComponentsFormatter {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = units
        formatter.unitsStyle = style
        return formatter
    }

    private static let days = formatter([.day], .short)
    private static let hours = formatter([.day, .hour], .abbreviated)

    var body: some View {
        let theme = AppTheme(palette, colorScheme)
        let day: TimeInterval = 24 * 60 * 60
        // Without a known sensor the setting is given in days, otherwise it is in seconds
        let sensorDays = self.sensorDays < 1000 ? self.sensorDays * day : self.sensorDays
        let age = -start.timeIntervalSinceNow
        let left = sensorDays - age
        let shown = displayExpiration ? left : age
        let color = left <= day ? theme.low : left <= 2 * day ? theme.high : theme.inRange
        let text = (shown < day ? Self.hours : Self.days).string(from: max(shown, 0)) ?? ""

        HStack(spacing: 7) {
            Circle()
                .trim(from: 0, to: min(max((displayExpiration ? left : age) / max(sensorDays, 1), 0.04), 1))
                .stroke(color, style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .background { Circle().stroke(theme.track, lineWidth: 2.6) }
                .frame(width: 13, height: 13)
            Text(text.replacingOccurrences(of: ",", with: ""))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(theme.label)
                .lineLimit(1)
        }
    }
}

struct HomeTile<Badge: View>: View {
    let title: String
    let value: String
    var unit: String = ""
    let fraction: Double
    let color: Color
    var valueColor: Color?
    @ViewBuilder var badge: () -> Badge

    @Environment(\.homeTileTitleSize) private var titleSize
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    var body: some View {
        let theme = AppTheme(palette, colorScheme)

        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: titleSize, weight: .medium))
                .foregroundStyle(theme.secondary)
                .frame(height: 14, alignment: .leading)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: 19, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(valueColor ?? theme.label)
                if !unit.isEmpty {
                    Text(unit)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.secondary)
                }
            }
            .frame(height: 23, alignment: .leading)
            GlassBar(fraction: fraction, color: color)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(18)
        .overlay(alignment: .topTrailing) { badge().offset(x: 3, y: -6) }
        .contentShape(Rectangle())
    }
}

/// All tiles beside each other have the same size of the title: the one with which the longest of them fits
enum HomeTileTitle {
    static let largest: CGFloat = 11.5

    static func size(_ titles: [String], rowWidth: CGFloat) -> CGFloat {
        guard rowWidth > 0, !titles.isEmpty else { return largest }
        let gaps = 8 * CGFloat(titles.count - 1)
        let room = (rowWidth - gaps) / CGFloat(titles.count) - 22
        let font = UIFont.systemFont(ofSize: largest, weight: .medium)
        let longest = titles.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        guard longest > room, longest > 0 else { return largest }
        return max(largest * room / longest * 0.98, 7)
    }
}

private struct HomeTileTitleSizeKey: EnvironmentKey {
    static let defaultValue = HomeTileTitle.largest
}

extension EnvironmentValues {
    var homeTileTitleSize: CGFloat {
        get { self[HomeTileTitleSizeKey.self] }
        set { self[HomeTileTitleSizeKey.self] = newValue }
    }
}

extension HomeTile where Badge == EmptyView {
    init(title: String, value: String, unit: String = "", fraction: Double, color: Color, valueColor: Color? = nil) {
        self.init(
            title: title,
            value: value,
            unit: unit,
            fraction: fraction,
            color: color,
            valueColor: valueColor,
            badge: { EmptyView() }
        )
    }
}

/// Reservoir and battery, or the time which is left for a pod or a patch.
struct HomePumpTiles: View {
    let reservoir: Decimal?
    let battery: Battery?
    let pumpName: String
    let expiresAt: Date?
    let timeZone: TimeZone?
    let hideBadge: Bool
    let needsConnection: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    @FetchRequest(
        entity: InsulinConcentration.entity(), sortDescriptors: [NSSortDescriptor(key: "date", ascending: true)]
    ) private var concentrations: FetchedResults<InsulinConcentration>

    /// The value of a pump which only knows that there is plenty
    private let plenty: Decimal = 0xDEAD_BEEF

    private var concentration: Double { concentrations.last?.concentration ?? 1 }
    private var isPatch: Bool { pumpName.contains("Medtrum") }
    private var isPod: Bool { pumpName.contains("Omni") }

    var body: some View {
        reservoirTile
        if isPod || isPatch || expiresAt != nil {
            lifeTile
        } else {
            batteryTile
        }
    }

    private var theme: AppTheme { AppTheme(palette, colorScheme) }

    private var emptyText: String {
        if needsConnection { return "!" }
        if isPod { return NSLocalizedString("No Pod", comment: "") }
        if isPatch { return NSLocalizedString("No Patch", comment: "") }
        return pumpName.isEmpty ? NSLocalizedString("No Pump", comment: "") : "?"
    }

    private var reservoirTile: some View {
        // As before: orange when 200 units would be filled to less than a seventh
        let amount = reservoir.map { Double(truncating: $0 as NSNumber) }
        let emptyPart = 1 - ((amount ?? 0) + 10) * 1.2 / 200
        let color = emptyPart > 0.85 ? theme.high : theme.insulin

        let text: String
        if let reservoir, !needsConnection, !((isPod || isPatch) && expiresAt == nil) {
            text = reservoir == plenty ?
                HomeFormat.text(Decimal(50 * concentration), HomeFormat.whole) + "+" :
                HomeFormat.text(reservoir * Decimal(concentration), HomeFormat.whole)
        } else {
            text = emptyText
        }
        let known = reservoir != nil && !needsConnection

        return HomeTile(
            title: NSLocalizedString("Reservoir", comment: "Home tile"),
            value: text,
            unit: known ? NSLocalizedString(" U", comment: "Insulin unit").trimmingCharacters(in: .whitespaces) : "",
            fraction: known ? (reservoir == plenty ? 1 : (amount ?? 0) / (expiresAt == nil ? 300 : 200)) : 0,
            color: color,
            valueColor: known ? nil : theme.lowText
        ) {
            HStack(spacing: 2) {
                if let timeZone, timeZone.secondsFromGMT() != TimeZone.current.secondsFromGMT() {
                    Image(systemName: "clock.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(Color(.warning))
                }
                if concentration != 1, !hideBadge {
                    Text(verbatim: "U" + HomeFormat.text(Decimal(concentration * 100), HomeFormat.whole))
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.red))
                }
            }
        }
    }

    private var batteryTile: some View {
        let percent = battery?.percent
        let color = percent == nil ? theme.secondary :
            (percent ?? 0) <= 10 ? theme.low : (percent ?? 0) <= 20 ? theme.high : theme.inRange
        return HomeTile(
            title: NSLocalizedString("Battery", comment: ""),
            value: percent.map { "\($0)" } ?? "--",
            unit: percent == nil ? "" : "%",
            fraction: Double(percent ?? 0) / 100,
            color: color
        )
    }

    private var lifeTile: some View {
        TimelineView(.everyMinute) { timeline in
            let left = expiresAt?.timeIntervalSince(timeline.date)
            let whole: TimeInterval = isPod ? 80 * 3600 : 10 * 24 * 3600
            HomeTile(
                title: NSLocalizedString((left ?? 1) > 0 ? "Time left" : "Replace", comment: "Pod or patch"),
                value: left.map { Self.duration($0) } ?? "--",
                fraction: max((left ?? 0) / whole, 0),
                color: (left ?? 0) < 8 * 3600 ? theme.low : (left ?? 0) < 24 * 3600 ? theme.high : theme.inRange,
                valueColor: (left ?? 4 * 3600) < 4 * 3600 ? theme.lowText : nil
            )
        }
    }

    private static func duration(_ interval: TimeInterval) -> String {
        let total = Int(abs(interval) / 60)
        let sign = interval < 0 ? "-" : ""
        let day = NSLocalizedString("d", comment: "abbreviation for days")
        let hour = NSLocalizedString("h", comment: "abbreviation for hours")
        let minute = NSLocalizedString("m", comment: "abbreviation for minutes")
        let (days, hours, minutes) = (total / 1440, total / 60 % 24, total % 60)
        if days > 0 { return "\(sign)\(days)\(day) \(hours)\(hour)" }
        if hours > 0 { return "\(sign)\(hours)\(hour)" + (interval < 0 ? " \(minutes)\(minute)" : "") }
        return "\(sign)\(minutes)\(minute)"
    }
}

/// The blue card while a bolus is given. Stop works at once, as before.
struct HomeBolusCard: View {
    let progress: Decimal
    let amount: Decimal
    let stop: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    var body: some View {
        let theme = AppTheme(palette, colorScheme)

        HStack(spacing: 12) {
            Image(systemName: "syringe.fill")
                .font(.system(size: 22))
                .foregroundStyle(theme.insulinText)
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: title)
                    .font(.system(size: 16.5, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(theme.label)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                GlassBar(
                    fraction: Double(truncating: progress as NSNumber),
                    color: theme.insulin,
                    height: 8
                )
            }
            Button(action: stop) {
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 3).frame(width: 12, height: 12)
                    Text(NSLocalizedString("Stop", comment: "Stop the bolus")).font(.system(size: 16.5, weight: .bold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 15)
                .frame(height: 46)
                .glassCapsule(tint: Color(red: 0.88, green: 0.2, blue: 0.17), strength: 0.9)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Stop"))
        }
        .padding(.leading, 16)
        .padding(.trailing, 9)
        .padding(.vertical, 9)
        .glassCard(24, tint: Color(red: 0.35, green: 0.65, blue: 1), strength: 0.5)
    }

    private var title: String {
        let given = HomeFormat.text(amount * progress, HomeFormat.one)
        return NSLocalizedString("Bolus", comment: "") + " " + given + " " + NSLocalizedString("of", comment: "") + " " +
            HomeFormat.text(amount, HomeFormat.two) + NSLocalizedString(" U", comment: "")
    }
}

import ActivityKit
import SwiftUI
import WidgetKit

/// The colours of the lock screen card and of the dynamic island, always on a dark ground.
enum LiveActivityPalette {
    static let high = Color(red: 1, green: 0.62, blue: 0.04)
    static let low = Color(red: 1, green: 0.41, blue: 0.38)
    static let inRange = Color(red: 0.19, green: 0.82, blue: 0.35)
    static let insulin = Color(red: 0.39, green: 0.61, blue: 1)
    static let carbs = Color(red: 1, green: 0.84, blue: 0.04)
    static let zt = Color(red: 0.6, green: 0.51, blue: 1)
    static let uam = Color(red: 1, green: 0.5, blue: 0.34)
    static let old = Color(white: 0.66)
    static let warning = Color(red: 1, green: 0.55, blue: 0.51)
    static let label = Color(white: 0.8)
}

extension LiveActivityAttributes.ContentState {
    func color(for value: Int16) -> Color {
        if value > chartHighThreshold { return LiveActivityPalette.high }
        if value < chartLowThreshold { return LiveActivityPalette.low }
        return LiveActivityPalette.inRange
    }

    /// `isStale` turns true at the stale date. The date is checked as well, for a card which is drawn later.
    func isOld(_ isStale: Bool) -> Bool {
        isStale || Date.now.timeIntervalSince(date) > LiveActivityAttributes.staleInterval
    }

    func glucoseColor(_ isStale: Bool) -> Color {
        if isOld(isStale) { return LiveActivityPalette.old }
        return glucose.map { color(for: $0) } ?? .white
    }
}

/// Minutes since the reading. The system counts them by itself, without an update from the app.
struct GlucoseAge: View {
    let date: Date

    var body: some View {
        // A counting text asks for much more room than it needs, a hidden sample gives the width.
        Text(verbatim: sample)
            .hidden()
            .overlay(alignment: .leading) {
                counter
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
    }

    private var sample: String {
        Duration.seconds(58 * 60).formatted(.units(allowed: [.minutes], width: .abbreviated))
    }

    @ViewBuilder private var counter: some View {
        if #available(iOS 18.0, *) {
            Text(
                .durationOffset(to: date),
                format: .units(
                    allowed: [.hours, .minutes],
                    width: .abbreviated,
                    maximumUnitCount: 1,
                    fractionalPart: .hide(rounded: .down)
                )
            )
        } else {
            Text(date, style: .relative)
        }
    }
}

/// Glucose, arrow and change, large. Used on the lock screen and in the expanded island.
struct GlucoseHeadline: View {
    let context: ActivityViewContext<LiveActivityAttributes>

    var body: some View {
        let state = context.state
        let color = state.glucoseColor(context.isStale)

        HStack(alignment: .center, spacing: 7) {
            Text(state.bg)
                .font(.system(size: 42, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(color)
                .minimumScaleFactor(0.7)

            if !state.isOld(context.isStale) {
                VStack(alignment: .center, spacing: 0) {
                    if let direction = state.direction {
                        Text(direction)
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(color)
                    }
                    Text(state.change)
                        .font(.system(size: 15, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                }
            }
        }
        .lineLimit(1)
    }
}

/// "3 min", or "old 18 min" in red when no new reading has come.
struct GlucoseAgeLabel: View {
    let context: ActivityViewContext<LiveActivityAttributes>

    var body: some View {
        let old = context.state.isOld(context.isStale)
        HStack(spacing: 4) {
            if old {
                Text(NSLocalizedString("old", comment: "Live activity, the glucose reading is old"))
            }
            GlucoseAge(date: context.state.date)
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(old ? LiveActivityPalette.warning : LiveActivityPalette.label)
        .lineLimit(1)
    }
}

/// The ring of the loop and the time of the last one. The same limits as before: 8 and 12 minutes.
struct LoopTimeLabel: View {
    let context: ActivityViewContext<LiveActivityAttributes>
    let size: CGFloat

    var body: some View {
        let age = Date.now.timeIntervalSince(context.state.loopDate) / 60

        HStack(spacing: 5) {
            Circle()
                .stroke(
                    age > 12 ? LiveActivityPalette.low : age > 8 ? LiveActivityPalette.high : LiveActivityPalette.inRange,
                    lineWidth: 2.2
                )
                .frame(width: size * 0.8, height: size * 0.8)
            Text(context.state.loopDate, style: .time)
                .font(.system(size: size, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Color(white: 0.9))
        }
        .lineLimit(1)
    }
}

/// The card on the lock screen.
struct LiveActivityCard: View {
    let context: ActivityViewContext<LiveActivityAttributes>

    var body: some View {
        let state = context.state
        let old = state.isOld(context.isStale)
        let transparency = min(max(state.transparency ?? 0.4, 0), 1)

        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 8) {
                GlucoseHeadline(context: context)
                    .layoutPriority(1)
                GlucoseAgeLabel(context: context)
                Spacer(minLength: 4)
                metric(
                    NSLocalizedString("Insulin", comment: "Live activity"),
                    state.iob + NSLocalizedString(" U", comment: "Insulin unit"),
                    LiveActivityPalette.insulin
                )
                metric(
                    NSLocalizedString("Food", comment: "Live activity"),
                    state.cob + NSLocalizedString(" g", comment: "gram of carbs"),
                    LiveActivityPalette.carbs
                )
            }

            if state.showChart,
               let readings = state.readings,
               let curve = GlucoseCurve(state: state, readings: readings, old: old)
            {
                GlucoseCurveView(curve: curve)
                    // iOS cuts off a card which is higher than 160 points
                    .frame(height: state.strip == nil ? 58 : 34)
                footer(curve, old: old)
            } else {
                HStack {
                    LoopTimeLabel(context: context, size: 12)
                    Spacer()
                    eventual(old: old)
                }
                .font(.system(size: 12))
            }

            if let strip = state.strip { LiveActivityStrip(strip: strip) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, state.strip == nil ? 11 : 9)
        .foregroundStyle(.white)
        .privacySensitive()
        // the lighter the card, the stronger the shadow which keeps the numbers readable
        .shadow(color: .black.opacity(max(transparency - 0.4, 0) * 1.5), radius: 1.5, y: 0.5)
        .background(Color.black.opacity(0.92 * (1 - transparency)))
        .activityBackgroundTint(Color.clear)
        .activitySystemActionForegroundColor(.white)
    }

    private func metric(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(LiveActivityPalette.label)
            Text(value)
                .font(.system(size: 17, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(color)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    private func eventual(old: Bool) -> some View {
        HStack(spacing: 3) {
            Text(NSLocalizedString("expected", comment: "Live activity, eventual glucose"))
            Text(old ? "-" : context.state.eventual)
                .fontWeight(.semibold)
                .monospacedDigit()
        }
        .foregroundStyle(Color(white: 0.9))
        .lineLimit(1)
    }

    private func footer(_ curve: GlucoseCurve, old: Bool) -> some View {
        HStack {
            LoopTimeLabel(context: context, size: 11.5)
            Spacer()
            eventual(old: old)
        }
        .overlay {
            if !old {
                GeometryReader { geometry in
                    Text(NSLocalizedString("now", comment: "Live activity, below the chart"))
                        .foregroundStyle(LiveActivityPalette.label)
                        .fixedSize()
                        .position(x: geometry.size.width * curve.nowFraction, y: geometry.size.height / 2)
                }
            }
        }
        .font(.system(size: 11.5))
        .frame(height: 14)
    }
}

/// What asks for an answer, in one coloured line
private struct LiveActivityStrip: View {
    let strip: LiveActivityAttributes.Strip

    var body: some View {
        HStack(spacing: 8) {
            AlertGlyph(kind: strip.kind)
                .frame(width: 14, height: 14)
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(strip.kind.color))
            Text(strip.title)
                .font(.system(size: 14.5, weight: .bold))
            Spacer(minLength: 6)
            Text(strip.detail)
                .font(.system(size: 14, weight: .semibold))
                .monospacedDigit()
        }
        .foregroundStyle(.white)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.leading, 4)
        .padding(.trailing, 11)
        .frame(height: 28)
        .background {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(strip.kind.stripColor)
                .overlay {
                    RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.white.opacity(0.25), lineWidth: 0.6)
                }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The points of the chart, as fractions of the width and height.
struct GlucoseCurve {
    struct Line: Identifiable {
        let id: Int
        let color: Color
        let from: CGPoint
        let to: CGPoint
    }

    struct Forecast: Identifiable {
        let id: Int
        let color: Color
        let dots: [CGPoint]
    }

    static let past: TimeInterval = 3 * 60 * 60
    static let ahead: TimeInterval = 90 * 60

    let nowFraction: CGFloat
    let lines: [Line]
    let forecasts: [Forecast]
    let last: CGPoint
    let lastColor: Color
    let band: ClosedRange<CGFloat>

    init?(state: LiveActivityAttributes.ContentState, readings: LiveActivityAttributes.ValueSeries, old: Bool) {
        let points = zip(readings.dates, readings.values).sorted { $0.0 < $1.0 }
        guard let newest = points.last else { return nil }

        let all: [(series: LiveActivityAttributes.ValueSeries?, color: Color)] = [
            (state.predictions?.zt, LiveActivityPalette.zt),
            (state.predictions?.iob, LiveActivityPalette.insulin),
            (state.predictions?.cob, LiveActivityPalette.carbs),
            (state.predictions?.uam, LiveActivityPalette.uam)
        ]
        let predicted: [(points: [(Date, Int16)], color: Color)] = old ? [] : all.compactMap { item in
            guard let series = item.series else { return nil }
            let points = zip(series.dates, series.values)
                .filter { $0.0 > newest.0 && $0.0 <= newest.0.addingTimeInterval(Self.ahead) }
            return points.isEmpty ? nil : (points: points, color: item.color)
        }

        let start = newest.0.addingTimeInterval(-Self.past)
        let length = Self.past + Self.ahead
        let values = (points.map(\.1) + predicted.flatMap { $0.points.map(\.1) }).map { Double($0) }
        let bottom = max(min(Double(state.chartLowThreshold) - 20, (values.min() ?? 0) - 8), 0)
        let top = max(Double(state.chartHighThreshold) + 30, (values.max() ?? 0) + 12)
        let height = max(top - bottom, 1)

        func y(_ value: Double) -> CGFloat {
            CGFloat(1 - (value - bottom) / height)
        }
        func place(_ point: (Date, Int16)) -> CGPoint {
            CGPoint(x: CGFloat(point.0.timeIntervalSince(start) / length), y: y(Double(point.1)))
        }

        nowFraction = CGFloat(Self.past / length)
        lines = zip(points, points.dropFirst()).enumerated().compactMap { index, pair in
            // a missing reading leaves a gap
            guard pair.0.0 >= start, pair.1.0.timeIntervalSince(pair.0.0) < 16 * 60 else { return nil }
            let middle = Int16(clamping: (Int(pair.0.1) + Int(pair.1.1)) / 2)
            return Line(
                id: index,
                color: old ? LiveActivityPalette.old : state.color(for: middle),
                from: place(pair.0),
                to: place(pair.1)
            )
        }
        forecasts = predicted.enumerated().map { index, item in
            Forecast(id: index, color: item.color, dots: item.points.map { place($0) })
        }
        last = place(newest)
        lastColor = old ? LiveActivityPalette.old : state.color(for: newest.1)

        let upper = y(Double(state.chartHighThreshold))
        band = upper ... max(upper, y(Double(state.chartLowThreshold)))
    }
}

struct GlucoseCurveView: View {
    let curve: GlucoseCurve

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(LiveActivityPalette.inRange.opacity(0.2))
                    .frame(width: size.width, height: (curve.band.upperBound - curve.band.lowerBound) * size.height)
                    .offset(y: curve.band.lowerBound * size.height)

                ForEach(curve.lines) { line in
                    Path { path in
                        path.move(to: scaled(line.from, size))
                        path.addLine(to: scaled(line.to, size))
                    }
                    .stroke(line.color, style: StrokeStyle(lineWidth: 2.8, lineCap: .round))
                }

                ForEach(curve.forecasts) { forecast in
                    Path { path in
                        for dot in forecast.dots {
                            let center = scaled(dot, size)
                            path.addEllipse(in: CGRect(x: center.x - 1.4, y: center.y - 1.4, width: 2.8, height: 2.8))
                        }
                    }
                    .fill(forecast.color)
                }

                Circle()
                    .fill(curve.lastColor)
                    .frame(width: 7, height: 7)
                    .padding(1.5)
                    .background(Circle().fill(Color.white))
                    .position(scaled(curve.last, size))
            }
        }
    }

    private func scaled(_ point: CGPoint, _ size: CGSize) -> CGPoint {
        CGPoint(x: point.x * size.width, y: point.y * size.height)
    }
}

/// Long press on the island: only what matters, in one row.
struct LiveActivityIslandExpanded: View {
    let context: ActivityViewContext<LiveActivityAttributes>

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            GlucoseHeadline(context: context)
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                HStack(spacing: 10) {
                    Text(context.state.iob + NSLocalizedString(" U", comment: "Insulin unit"))
                        .foregroundStyle(LiveActivityPalette.insulin)
                    Text(context.state.cob + NSLocalizedString(" g", comment: "gram of carbs"))
                        .foregroundStyle(LiveActivityPalette.carbs)
                }
                .font(.system(size: 21, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                HStack(spacing: 9) {
                    LoopTimeLabel(context: context, size: 13)
                    GlucoseAgeLabel(context: context)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }
}

/// Right side of the island: the change, or the age when the reading is old.
struct LiveActivityIslandDelta: View {
    let context: ActivityViewContext<LiveActivityAttributes>

    var body: some View {
        Group {
            if context.state.isOld(context.isStale) {
                GlucoseAge(date: context.state.date)
                    .foregroundStyle(LiveActivityPalette.warning)
            } else {
                Text(context.state.change.isEmpty ? "--" : context.state.change)
            }
        }
        // The same as the glucose on the other side
        .font(.system(size: 18, weight: .bold))
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.trailing, 4)
    }
}

import SwiftUI

/// A loop of today which did not reach its end, and why. Made of the record iAPS writes for each loop.
struct FailedLoop: Identifiable, Equatable {
    enum Reason: Int, CaseIterable {
        /// The command was never sent
        case noConnection
        /// Sent, but the pump did not answer
        case noAnswer
        case pumpError
        case other
        /// No error: the loop waited for a bolus
        case bolus

        var text: String {
            switch self {
            case .noConnection: return NSLocalizedString("No connection to the pump", comment: "Why a loop failed")
            case .noAnswer: return NSLocalizedString("The pump did not answer", comment: "Why a loop failed")
            case .pumpError: return NSLocalizedString("Another error of the pump", comment: "Why a loop failed")
            case .other: return NSLocalizedString("Another reason", comment: "Why a loop failed")
            case .bolus: return NSLocalizedString("Waited for the bolus", comment: "Not an error of the loop")
            }
        }

        var isPump: Bool { self == .noConnection || self == .noAnswer || self == .pumpError }
    }

    let date: Date
    let reason: Reason

    var id: Date { date }

    /// Newest first
    static func from(_ records: [LoopStatRecord]) -> [FailedLoop] {
        records.compactMap { record in
            guard let date = record.start, let status = record.loopStatus,
                  !status.contains("Success"), status != "Starting"
            else { return nil }
            return FailedLoop(date: date, reason: reason(status))
        }
    }

    static func reason(_ status: String) -> Reason {
        if status.hasPrefix(NSLocalizedString("Pump is Busy.", comment: "Pump Error")) || status.hasPrefix("Pump is Busy.") {
            return .bolus
        }
        if status.contains("Failed to make a connection") { return .noConnection }
        if status.contains("Unknown error occured") { return .noAnswer }
        return status.hasPrefix("Pump error") ? .pumpError : .other
    }
}

/// How many loops of today came to their end. Those which only waited for a bolus are no errors.
struct LoopSuccess {
    let done: Int
    let expected: Int
    let errors: [FailedLoop]
    let percent: Double

    /// Without errors these are the numbers as before
    init(loops: Int, readings: Int, percent: Double, failed: [FailedLoop]) {
        errors = failed.filter { $0.reason != .bolus }
        expected = readings
        guard !errors.isEmpty else {
            done = loops
            self.percent = percent
            return
        }
        done = max((readings > 0 ? min(loops, readings) : loops) - errors.count, 0)
        self.percent = readings > 0 ? min(Double(done) / Double(readings) * 100, 100) : 0
    }

    func color(_ theme: AppTheme) -> Color { percent >= 90 ? theme.inRange : percent >= 75 ? theme.high : theme.low }
    func textColor(_ theme: AppTheme) -> Color {
        percent >= 90 ? theme.inRangeText : percent >= 75 ? theme.highText : theme.lowText
    }

    var percentText: String { HomeFormat.text(Decimal(percent), HomeFormat.one) + "%" }
}

/// Opens from the orange button of the card "Today"
struct HomeLoopsSheet: View {
    let success: LoopSuccess
    let failed: [FailedLoop]

    @State private var showsConnection = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    var body: some View {
        let theme = AppTheme(palette, colorScheme)

        VStack(spacing: 0) {
            GlassHeader(title: "Loops today") {
                EmptyView()
            } trailing: {
                GlassPill(title: "Done") { dismiss() }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    summary(theme)
                    if !failed.isEmpty {
                        title("Reason", theme)
                        reasons(theme)
                        title("When", theme)
                        times(theme)
                    }
                    connection(theme)
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 30)
            }
        }
        .background { GlassPage(kind: .home) }
        .presentationDragIndicator(.visible)
        .sheet(isPresented: $showsConnection) { PumpLinkSheet() }
    }

    private func summary(_ theme: AppTheme) -> some View {
        VStack(spacing: 10) {
            HStack {
                Text(verbatim: doneText).foregroundStyle(theme.label)
                Spacer(minLength: 12)
                Text(verbatim: success.percentText).fontWeight(.bold).foregroundStyle(success.textColor(theme))
            }
            .font(.system(size: 16, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            GlassBar(fraction: success.percent / 100, color: success.color(theme), height: 10)
        }
        .padding(16)
        .glassCard(22)
    }

    private func connection(_ theme: AppTheme) -> some View {
        Button { showsConnection = true } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Connection to the pump")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(theme.label)
                    Text("live and history")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(theme.secondary)
                }
                Spacer(minLength: 12)
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(theme.insulinText)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 16)
            .frame(minHeight: 62)
            .glassCard(22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 4)
    }

    private var doneText: String {
        let of = NSLocalizedString("of", comment: "")
        return NSLocalizedString("Successful", comment: "Loops") + " \(success.done) \(of) \(success.expected)"
    }

    private func title(_ text: LocalizedStringKey, _ theme: AppTheme) -> some View {
        Text(text)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(theme.secondary)
            .padding(.leading, 16)
            .padding(.top, 8)
    }

    private func reasons(_ theme: AppTheme) -> some View {
        let found = FailedLoop.Reason.allCases.filter { reason in failed.contains { $0.reason == reason } }

        return VStack(spacing: 0) {
            ForEach(found, id: \.self) { reason in
                HStack {
                    Text(verbatim: name(reason))
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(theme.label)
                    Spacer(minLength: 12)
                    Text(verbatim: number(reason))
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(reason == .bolus ? theme.secondary : theme.highText)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(minHeight: 46)
                if reason != found.last { line(theme) }
            }
        }
        .padding(.horizontal, 16)
        .glassCard(22)
    }

    private func name(_ reason: FailedLoop.Reason) -> String {
        guard reason == .bolus else { return reason.text }
        return reason.text + ", " + NSLocalizedString("not an error", comment: "Waited for the bolus")
    }

    private func number(_ reason: FailedLoop.Reason) -> String {
        String(failed.filter { $0.reason == reason }.count)
    }

    private func times(_ theme: AppTheme) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(failed) { loop in
                HStack(spacing: 14) {
                    Text(loop.date, format: .dateTime.hour(.twoDigits(amPM: .abbreviated)).minute(.twoDigits))
                        .font(.system(size: 16, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(theme.label)
                    Text(verbatim: loop.reason.text)
                        .font(.system(size: 15.5, weight: .medium))
                        .foregroundStyle(loop.reason == .bolus ? theme.secondary : theme.highText)
                    Spacer(minLength: 0)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(minHeight: 44)
                if loop.id != failed.last?.id { line(theme) }
            }
        }
        .padding(.horizontal, 16)
        .glassCard(22)
    }

    private func line(_ theme: AppTheme) -> some View {
        Rectangle().fill(theme.line.opacity(0.5)).frame(height: 0.5)
    }
}

/// The two buttons under the loops of the card "Today"
struct HomeCardButton: View {
    let title: String
    let systemImage: String
    let tint: Color
    let color: Color
    var isWide = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: systemImage).font(.system(size: 14, weight: .semibold))
                Text(verbatim: title).font(.system(size: 15, weight: .semibold))
            }
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 14)
            .frame(maxWidth: isWide ? .infinity : nil, minHeight: 34)
            .glassCapsule(tint: tint, strength: 0.2)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// The card of a bolus which is being stopped by hand, until it is known how it ended
struct HomeBolusStopCard: View {
    let stop: BolusStop
    let stopAgain: () -> Void
    let seen: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    var body: some View {
        let theme = AppTheme(palette, colorScheme)
        let look = self.look(theme)

        HStack(spacing: 12) {
            Image(systemName: look.symbol)
                .font(.system(size: 24))
                .foregroundStyle(look.color)
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: title)
                    .font(.system(size: 16.5, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(stop.phase == .stopping ? theme.label : look.color)
                if stop.isOpen {
                    GlassBar(fraction: fraction, color: stop.phase == .stopping ? theme.insulin : theme.low, height: 8)
                } else {
                    Text(verbatim: given)
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundStyle(theme.label)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            if stop.phase == .notStopped {
                button("Stop", "Stop the bolus", Color(red: 0.88, green: 0.2, blue: 0.17), square: true, stopAgain)
            } else if needsAnswer {
                button("Seen", "The user has seen that the bolus was not stopped", Color(white: 0.48), square: false, seen)
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, stop.phase == .notStopped || needsAnswer ? 9 : 16)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
        .glassCard(24, tint: look.tint, strength: 0.5)
    }

    private var needsAnswer: Bool { stop.phase == .finished || stop.isUncertain }

    private var fraction: Double {
        guard let delivered = stop.delivered, stop.amount > 0 else { return 0 }
        return Double(truncating: (delivered / stop.amount) as NSNumber)
    }

    private func look(_ theme: AppTheme) -> (symbol: String, color: Color, tint: Color) {
        switch stop.phase {
        case .stopping: return ("syringe.fill", theme.insulinText, Color(red: 0.35, green: 0.65, blue: 1))
        case .stopped where !stop.isUncertain: return ("checkmark.circle.fill", theme.inRangeText, theme.inRange)
        default: return ("exclamationmark.circle.fill", theme.lowText, theme.low)
        }
    }

    private var amounts: String? {
        guard let delivered = stop.delivered else { return nil }
        return HomeFormat.text(delivered, HomeFormat.one) + " " + NSLocalizedString("of", comment: "") + " " +
            HomeFormat.text(stop.amount, HomeFormat.two) + NSLocalizedString(" U", comment: "")
    }

    private var title: String {
        switch stop.phase {
        case .stopping:
            return NSLocalizedString("Stopping…", comment: "The bolus") + (amounts.map { " " + $0 } ?? "")
        case .notStopped:
            return NSLocalizedString("NOT stopped", comment: "The bolus goes on") + (amounts.map { ", " + $0 } ?? "")
        case .stopped where !stop.isUncertain:
            return NSLocalizedString("The bolus is stopped", comment: "")
        case .stopped:
            return NSLocalizedString("The pump answers again", comment: "After a late stop of the bolus")
        case .finished:
            return NSLocalizedString("Could not be stopped", comment: "The bolus")
        }
    }

    private var given: String {
        guard let amounts else {
            return NSLocalizedString("look at the pump how much was given", comment: "After a stop of the bolus")
        }
        return NSLocalizedString("given:", comment: "Before the units of a bolus") + " " + amounts
    }

    private func button(
        _ title: String,
        _ comment: String,
        _ color: Color,
        square: Bool,
        _ action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if square { RoundedRectangle(cornerRadius: 3).frame(width: 12, height: 12) }
                Text(NSLocalizedString(title, comment: comment)).font(.system(size: 16.5, weight: .bold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 15)
            .frame(height: 46)
            .glassCapsule(tint: color, strength: 0.9)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

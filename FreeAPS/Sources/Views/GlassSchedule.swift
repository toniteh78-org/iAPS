import SwiftUI

/// One line of a daily schedule. Time and value are positions in the lists which the editor offers.
struct ScheduleEntry: Identifiable, Equatable {
    let id: UUID
    var time: Int
    var value: Int
}

/// A schedule for 24 hours: basal, ISF, carb ratio or target. It only changes the entries, the page saves them.
struct GlassSchedule<Extra: View>: View {
    let color: Color
    let textColor: Color
    let page: GlassPage.Kind
    /// Seconds from midnight
    let times: [TimeInterval]
    let values: [Decimal]
    let unit: String
    let text: (Decimal) -> String
    var totalUnit: String?
    let saveTitle: String
    var isSaving = false
    /// Nil when saving has no answer to wait for, as from the pump
    var isSaved: Bool?
    let prepare: () -> Void
    let load: () -> [ScheduleEntry]
    let store: ([ScheduleEntry]) -> Void
    let save: () -> Void
    @ViewBuilder let extra: () -> Extra

    @State private var entries: [ScheduleEntry] = []
    /// As it is saved now, to show what has been changed
    @State private var saved: [ScheduleEntry] = []
    @State private var onItsWay: [ScheduleEntry] = []
    @State private var openID: UUID?
    @State private var isLoaded = false
    @State private var now = Date()

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    private let clock = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    private var theme: AppTheme { AppTheme(palette, colorScheme) }
    private var sorted: [ScheduleEntry] { entries.sorted { $0.time < $1.time } }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                Form {
                    extra().listRowBackground(theme.row)

                    Section {
                        ScheduleChart(
                            points: sorted.compactMap(point),
                            old: oldPoint,
                            selected: openID.flatMap { id in sorted.firstIndex { $0.id == id } },
                            now: minuteNow,
                            color: color,
                            text: text
                        )
                        .frame(height: 158)
                        .padding(.vertical, 4)
                    }
                    .listRowBackground(theme.row)

                    Section {
                        ForEach(entries) { entry in
                            row(entry)
                                .id(entry.id)
                                .listRowBackground(rowBackground(entry))
                                .swipeActions(edge: .trailing) {
                                    Button(role: .destructive) { remove(entry) } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                        }
                        if canAdd {
                            Button { add(proxy) } label: {
                                Label("Add", systemImage: "plus")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(textColor)
                                    .frame(maxWidth: .infinity, minHeight: 32)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .listRowBackground(theme.row)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }

            bottom
        }
        .background { GlassPage(kind: page) }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .onAppear(perform: start)
        .onReceive(clock) { now = $0 }
        .onChange(of: entries) {
            if isLoaded { store(sorted) }
        }
        .onChange(of: isSaved) {
            if isSaved == true { saved = onItsWay }
        }
    }

    // MARK: - Rows

    @ViewBuilder private func row(_ entry: ScheduleEntry) -> some View {
        let isOpen = openID == entry.id
        let before = saved.first { $0.id == entry.id }

        VStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: clockText(entry.time) + " – " + endText(entry))
                    .font(.body.weight(.semibold))
                    .foregroundStyle(isOpen ? textColor : theme.label)
                if isNow(entry) {
                    Text("now")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(color))
                }
                Spacer(minLength: 4)
                if let before, before.value != entry.value {
                    Text(verbatim: valueText(before.value)).font(.subheadline).strikethrough().foregroundStyle(theme.secondary)
                }
                Text(verbatim: valueText(entry.value))
                    .font(.body.weight(.bold))
                    .foregroundStyle(isOpen ? textColor : theme.label)
                    .layoutPriority(1)
                Text(verbatim: unit).font(.footnote).foregroundStyle(theme.secondary)
            }
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(minHeight: 32)
            .contentShape(Rectangle())
            .onTapGesture { toggle(entry) }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)

            if isOpen { wheels(entry, before) }
        }
    }

    @ViewBuilder private func wheels(_ entry: ScheduleEntry, _ before: ScheduleEntry?) -> some View {
        HStack(spacing: 0) {
            Picker("Time", selection: binding(entry.id, \.time, entry.time)) {
                ForEach(freeTimes(entry), id: \.self) { Text(verbatim: clockText($0)).tag($0) }
            }
            .pickerStyle(.wheel)
            .frame(maxWidth: .infinity)
            .clipped()
            Picker("Value", selection: binding(entry.id, \.value, entry.value)) {
                ForEach(values.indices, id: \.self) { Text(verbatim: valueText($0)).tag($0) }
            }
            .pickerStyle(.wheel)
            .frame(maxWidth: .infinity)
            .clipped()
        }
        .labelsHidden()
        .frame(height: 150)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(color.opacity(0.08)))

        HStack {
            if let before, before.value != entry.value || before.time != entry.time {
                Button { revert(before) } label: {
                    Text(verbatim: NSLocalizedString("Revert", comment: "Back to the saved value") + " " + valueText(before.value))
                        .foregroundStyle(theme.secondary)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .contentShape(Rectangle())
                }
            }
            Button { remove(entry) } label: {
                Text("Delete")
                    .foregroundStyle(theme.lowText)
                    .frame(maxWidth: .infinity, minHeight: 38)
                    .contentShape(Rectangle())
            }
        }
        .font(.callout.weight(.semibold))
        .buttonStyle(.borderless)
    }

    private func rowBackground(_ entry: ScheduleEntry) -> some View {
        ZStack {
            theme.row
            if isNow(entry) {
                LinearGradient(colors: [color.opacity(0.2), color.opacity(0.02)], startPoint: .leading, endPoint: .trailing)
            }
        }
    }

    private var bottom: some View {
        VStack(spacing: 8) {
            if let totalUnit {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("Total for the day").foregroundStyle(theme.label)
                    Spacer(minLength: 6)
                    let sum = total(entries)
                    let before = total(saved)
                    if isLoaded, sum != before {
                        Text(verbatim: text(before)).font(.subheadline).strikethrough().foregroundStyle(theme.secondary)
                    }
                    Text(verbatim: text(sum) + " " + totalUnit).font(.body.weight(.bold)).foregroundStyle(theme.label)
                }
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 18)
            }
            ZStack(alignment: .leading) {
                GlassAction(
                    title: isSaving ? NSLocalizedString("Saving...", comment: "") : saveTitle,
                    color: color,
                    enabled: isLoaded && !isSaving && !entries.isEmpty
                ) { saveAll() }
                if isSaving { ProgressView().padding(.leading, 22) }
            }
            .padding(.horizontal, 16)
        }
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background {
            theme.bar.opacity(0.92)
                .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 0.5) }
                .ignoresSafeArea(edges: .bottom)
        }
    }

    // MARK: - Changes

    private func start() {
        now = Date()
        guard !isLoaded else { return }
        // The page puts its entries in order a moment later, on the same queue
        prepare()
        DispatchQueue.main.async {
            guard !isLoaded else { return }
            entries = load()
            saved = entries
            isLoaded = true
        }
    }

    private func toggle(_ entry: ScheduleEntry) {
        withAnimation {
            openID = openID == entry.id ? nil : entry.id
            order()
        }
    }

    /// Only when no wheel turns, or else the rows would jump under the finger
    private func order() {
        var new = sorted
        // A day begins at midnight
        if let first = new.first, first.time != 0 { new[0].time = 0 }
        if new != entries { entries = new }
    }

    private var canAdd: Bool {
        guard let last = sorted.last else { return isLoaded }
        return last.time < times.count - 1
    }

    private func add(_ proxy: ScrollViewProxy) {
        let last = sorted.last
        let new = ScheduleEntry(id: UUID(), time: last.map { $0.time + 1 } ?? 0, value: last?.value ?? 0)
        withAnimation {
            entries = sorted + [new]
            openID = new.id
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            withAnimation { proxy.scrollTo(new.id, anchor: .center) }
        }
    }

    private func remove(_ entry: ScheduleEntry) {
        withAnimation {
            entries.removeAll { $0.id == entry.id }
            if openID == entry.id { openID = nil }
            order()
        }
    }

    private func revert(_ before: ScheduleEntry) {
        guard let index = entries.firstIndex(where: { $0.id == before.id }) else { return }
        entries[index].value = before.value
        if !entries.contains(where: { $0.id != before.id && $0.time == before.time }) {
            entries[index].time = before.time
        }
    }

    private func saveAll() {
        openID = nil
        order()
        onItsWay = sorted
        store(sorted)
        save()
        if isSaved == nil { saved = onItsWay }
    }

    /// Two entries can't begin at the same time, and the first one always begins at midnight
    private func freeTimes(_ entry: ScheduleEntry) -> [Int] {
        guard sorted.first?.id != entry.id else { return [entry.time] }
        let taken = Set(entries.filter { $0.id != entry.id }.map(\.time))
        return times.indices.filter { $0 > 0 && !taken.contains($0) }
    }

    private func binding(_ id: UUID, _ path: WritableKeyPath<ScheduleEntry, Int>, _ value: Int) -> Binding<Int> {
        Binding(
            get: { entries.first { $0.id == id }?[keyPath: path] ?? value },
            set: { new in
                guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
                entries[index][keyPath: path] = new
            }
        )
    }

    // MARK: - Texts and numbers

    private func minutes(_ time: Int) -> Int { times.indices.contains(time) ? Int(times[time] / 60) : 0 }

    private func end(_ entry: ScheduleEntry, in list: [ScheduleEntry]) -> Int {
        list.map(\.time).filter { $0 > entry.time }.min().map(minutes) ?? 24 * 60
    }

    private var minuteNow: Int {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: now)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    private func isNow(_ entry: ScheduleEntry) -> Bool {
        minutes(entry.time) <= minuteNow && minuteNow < end(entry, in: entries)
    }

    /// Always 24 hours
    private func clockText(_ time: Int) -> String { Self.clock(minutes(time)) }
    private func endText(_ entry: ScheduleEntry) -> String { Self.clock(end(entry, in: entries)) }

    private static func clock(_ minutes: Int) -> String {
        "\(minutes / 60):" + (minutes % 60 < 10 ? "0" : "") + "\(minutes % 60)"
    }

    private func amount(_ value: Int) -> Decimal { values.indices.contains(value) ? values[value] : 0 }
    private func valueText(_ value: Int) -> String { text(amount(value)) }

    private func total(_ list: [ScheduleEntry]) -> Decimal {
        list.reduce(Decimal(0)) { sum, entry in
            let length = Decimal(end(entry, in: list) - minutes(entry.time)) / 60
            return sum + length * amount(entry.value)
        }
    }

    private func point(_ entry: ScheduleEntry) -> ScheduleChart.Point? {
        ScheduleChart.Point(
            start: minutes(entry.time),
            end: end(entry, in: entries),
            value: Double(truncating: amount(entry.value) as NSNumber)
        )
    }

    /// The saved value of the open entry, while it is being changed
    private var oldPoint: ScheduleChart.Point? {
        guard let openID, let entry = entries.first(where: { $0.id == openID }),
              let before = saved.first(where: { $0.id == openID }), before.value != entry.value else { return nil }
        return ScheduleChart.Point(
            start: minutes(entry.time),
            end: end(entry, in: entries),
            value: Double(truncating: amount(before.value) as NSNumber)
        )
    }
}

/// The steps of a schedule over a day
struct ScheduleChart: View {
    struct Point {
        /// Minutes from midnight
        let start: Int
        let end: Int
        let value: Double
    }

    let points: [Point]
    let old: Point?
    let selected: Int?
    let now: Int?
    let color: Color
    let text: (Decimal) -> String
    /// A whole second schedule, dashed: what is valid now, while the points are a proposal
    var before: [Point] = []
    /// The points which are different from it
    var changed: [Int] = []

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    private var highest: Double {
        max((points + before).map(\.value).max() ?? 0, old?.value ?? 0) * 1.1
    }

    /// At most four lines above zero
    private var step: Double {
        let steps: [Double] = [0.01, 0.02, 0.05, 0.1, 0.2, 0.5, 1, 2, 5, 10, 20, 50, 100, 200]
        return steps.first { highest <= $0 * 4 } ?? 500
    }

    private var top: Double {
        max((highest / step).rounded(.up), 1) * step
    }

    var body: some View {
        let theme = AppTheme(palette, colorScheme)

        GeometryReader { geo in
            let width = max(geo.size.width - 38, 1)
            let height = max(geo.size.height - 24, 1)
            let x: (Int) -> CGFloat = { CGFloat($0) / (24 * 60) * width }
            let y: (Double) -> CGFloat = { 6 + CGFloat(1 - $0 / top) * (height - 6) }
            let lines = Array(0 ... Int((top / step).rounded()))

            ZStack(alignment: .topLeading) {
                Path { path in
                    for line in lines {
                        path.move(to: CGPoint(x: 0, y: y(Double(line) * step)))
                        path.addLine(to: CGPoint(x: width, y: y(Double(line) * step)))
                    }
                    for hour in [0, 6, 12, 18, 24] {
                        path.move(to: CGPoint(x: x(hour * 60), y: 6))
                        path.addLine(to: CGPoint(x: x(hour * 60), y: height))
                    }
                }
                .stroke(theme.line, style: StrokeStyle(lineWidth: 0.8, dash: [2, 4]))

                ForEach(lines, id: \.self) { line in
                    Text(verbatim: text(rounded(Double(line) * step)))
                        .fixedSize()
                        .position(x: width + 20, y: y(Double(line) * step))
                }
                ForEach([0, 6, 12, 18], id: \.self) { hour in
                    Text(verbatim: "\(hour)").fixedSize().position(x: x(hour * 60) + 6, y: height + 13)
                }

                Path { path in
                    for point in points {
                        path.addRect(rect(point, x, y))
                    }
                }
                .fill(color.opacity(0.2))

                if let selected, points.indices.contains(selected) {
                    Path(rect(points[selected], x, y)).fill(color.opacity(0.42))
                }

                Path { path in
                    for index in changed where points.indices.contains(index) {
                        let point = points[index]
                        path.addRect(CGRect(x: x(point.start), y: 6, width: x(point.end) - x(point.start), height: height - 6))
                    }
                }
                .fill(color.opacity(0.14))

                steps(before, x, y)
                    .stroke(theme.secondary, style: StrokeStyle(lineWidth: 2, dash: [4, 4]))

                steps(points, x, y)
                    .stroke(color, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))

                if let old {
                    Path { path in
                        path.move(to: CGPoint(x: x(old.start), y: y(old.value)))
                        path.addLine(to: CGPoint(x: x(old.end), y: y(old.value)))
                    }
                    .stroke(theme.secondary, style: StrokeStyle(lineWidth: 2, dash: [3, 3]))
                }

                if let now {
                    Path { path in
                        path.move(to: CGPoint(x: x(now), y: 4))
                        path.addLine(to: CGPoint(x: x(now), y: height))
                    }
                    .stroke(theme.label, lineWidth: 1.4)
                    Circle().fill(theme.label).frame(width: 7, height: 7).position(x: x(now), y: 4)
                }
            }
            .font(.system(size: 12.5))
            .foregroundStyle(theme.secondary)
        }
        .accessibilityHidden(true)
    }

    private func steps(_ list: [Point], _ x: (Int) -> CGFloat, _ y: (Double) -> CGFloat) -> Path {
        var path = Path()
        for (index, point) in list.enumerated() {
            let from = CGPoint(x: x(point.start), y: y(point.value))
            if index == 0 { path.move(to: from) } else { path.addLine(to: from) }
            path.addLine(to: CGPoint(x: x(point.end), y: y(point.value)))
        }
        return path
    }

    private func rect(_ point: Point, _ x: (Int) -> CGFloat, _ y: (Double) -> CGFloat) -> CGRect {
        CGRect(x: x(point.start), y: y(point.value), width: x(point.end) - x(point.start), height: y(0) - y(point.value))
    }

    private func rounded(_ value: Double) -> Decimal {
        Decimal(string: String(format: "%.2f", value)) ?? 0
    }
}

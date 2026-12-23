import PDFKit
import SwiftUI
import Swinject
import UIKit
import UserNotifications

// Report module, screens. They only show what RptBuilder has read.

// MARK: - Theme

enum RptThemeKind: String, CaseIterable, Identifiable {
    case light
    case dark
    case color

    var id: String { rawValue }

    func title(_ l: RptLang) -> String {
        switch self {
        case .light: return l.t("Светла", "Hell", "Light")
        case .dark: return l.t("Тъмна", "Dunkel", "Dark")
        case .color: return l.t("Цветна", "Bunt", "Colorful")
        }
    }

    var ink: RptInk {
        switch self {
        case .light: return .light
        case .dark: return .dark
        case .color: return .color
        }
    }

    var scheme: ColorScheme { self == .light ? .light : .dark }

    var background: Color {
        switch self {
        case .light: return Color(red: 0.949, green: 0.949, blue: 0.969)
        case .dark: return .black
        case .color: return Color(red: 0.141, green: 0.082, blue: 0.337)
        }
    }

    var card: Color {
        switch self {
        case .light: return .white
        case .dark: return Color(red: 0.11, green: 0.11, blue: 0.118)
        case .color: return Color(red: 0.259, green: 0.173, blue: 0.549)
        }
    }

    var accent: Color {
        switch self {
        case .light: return Color(red: 0, green: 0.478, blue: 1)
        case .dark: return Color(red: 0.039, green: 0.518, blue: 1)
        case .color: return Color(red: 1, green: 0.784, blue: 0.353)
        }
    }

    var label: Color { Color(ink.label) }
    var secondary: Color { Color(ink.secondary) }
    var line: Color { Color(ink.line) }
}

extension View {
    /// Real glass on iOS 26, the older blur material before that.
    @ViewBuilder func rptGlass() -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular, in: Capsule())
        } else {
            background(.ultraThinMaterial, in: Capsule())
        }
    }

    func rptCard(_ t: RptThemeKind) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(t.card))
    }

    func rptScreen(_ t: RptThemeKind) -> some View {
        background(t.background.ignoresSafeArea())
            .environment(\.colorScheme, t.scheme)
            .toolbarColorScheme(t.scheme, for: .navigationBar)
            .tint(t.accent)
    }
}

/// Chart that is drawn with the same code as the PDF.
struct RptCanvas: View {
    let draw: (RptPen, CGSize) -> Void

    var body: some View {
        Canvas { context, size in
            context.withCGContext { cg in
                UIGraphicsPushContext(cg)
                draw(RptPen(cg), size)
                UIGraphicsPopContext()
            }
        }
    }
}

struct RptFace: View {
    let score: Int
    let theme: RptThemeKind
    var size: CGFloat = 32

    var body: some View {
        RptCanvas { pen, box in
            let r = Double(min(box.width, box.height)) / 2
            pen.face(r, r, r, score, theme.ink)
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Choices of the user (kept in UserDefaults of the report only)

enum RptShow: String, CaseIterable, Identifiable {
    case range
    case goals
    case days
    case food
    case micros
    case insulin
    case basal
    case pump
    case algorithm
    case cycles
    case profile

    var id: String { rawValue }

    func title(_ l: RptLang) -> String {
        switch self {
        case .range: return l.t("Време в диапазон", "Zeit im Zielbereich", "Time in range")
        case .goals: return l.t("Цели и усмивки", "Ziele und Smileys", "Goals and smileys")
        case .days: return l.t("По дни", "Nach Tagen", "By day")
        case .food: return l.t("Храна, бележки и FPU", "Essen, Notizen und FPE", "Food, notes and FPU")
        case .micros: return l.t("Витамини и минерали", "Vitamine und Mineralstoffe", "Vitamins and minerals")
        case .insulin: return l.t("Инсулин: болуси и SMB", "Insulin: Boli und SMB", "Insulin: boluses and SMB")
        case .basal: return l.t("Базал (изчислен)", "Basal (berechnet)", "Basal (calculated)")
        case .pump: return l.t("Помпа и грешки", "Pumpe und Fehler", "Pump and errors")
        case .algorithm: return l.t("Алгоритъм, Override и цели", "Algorithmus, Override, Ziele", "Algorithm, overrides, targets")
        case .cycles: return l.t("Всички цикли", "Alle Zyklen", "All loop cycles")
        case .profile: return l.t("Настройки на профила", "Profileinstellungen", "Profile settings")
        }
    }
}

final class RptPrefs: ObservableObject {
    private let store = UserDefaults.standard

    @Published var lang: RptLang { didSet { store.set(lang.rawValue, forKey: "rpt.lang") } }
    @Published var mmol: Bool { didSet { store.set(mmol, forKey: "rpt.mmol") } }
    @Published var theme: RptThemeKind { didSet { store.set(theme.rawValue, forKey: "rpt.theme") } }
    @Published var economy: Bool { didSet { store.set(economy, forKey: "rpt.economy") } }
    @Published var hidden: Set<RptShow> { didSet { store.set(hidden.map { $0.rawValue }, forKey: "rpt.hidden") } }
    @Published var pdfHidden: Set<RptPdfPart> { didSet { store.set(pdfHidden.map { $0.rawValue }, forKey: "rpt.pdfHidden") } }
    /// U200 in the pump while iAPS is set to U100 with halved settings.
    @Published var u200: Bool { didSet { store.set(u200, forKey: "rpt.u200") } }
    /// Only for the title of the PDF. It stays on this phone.
    @Published var name: String { didSet { store.set(name, forKey: "rpt.name") } }
    @Published var birth: Date? {
        didSet {
            store.set(true, forKey: "rpt.birthChosen")
            if let b = birth {
                store.set(b.timeIntervalSince1970, forKey: "rpt.birth")
            } else {
                store.removeObject(forKey: "rpt.birth")
            }
        }
    }

    @Published var goals: RptGoals {
        didSet {
            store.set(goals.minInRange, forKey: "rpt.goalRange")
            store.set(goals.maxLow, forKey: "rpt.goalLow")
        }
    }

    init(resolver: Resolver) {
        lang = RptLang(rawValue: store.string(forKey: "rpt.lang") ?? "") ?? .bg
        if store.object(forKey: "rpt.mmol") != nil {
            mmol = store.bool(forKey: "rpt.mmol")
        } else {
            mmol = resolver.resolve(SettingsManager.self)?.settings.units != .mgdL
        }
        theme = RptThemeKind(rawValue: store.string(forKey: "rpt.theme") ?? "") ?? .light
        economy = store.bool(forKey: "rpt.economy")
        u200 = store.bool(forKey: "rpt.u200")
        name = store.string(forKey: "rpt.name") ?? ""
        if store.bool(forKey: "rpt.birthChosen") {
            _birth = Published(
                initialValue: store.object(forKey: "rpt.birth") == nil
                    ? nil : Date(timeIntervalSince1970: store.double(forKey: "rpt.birth"))
            )
        } else {
            // The date from Settings -> Sharing is offered if there is one.
            let known = resolver.resolve(SettingsManager.self)?.settings.birthDate ?? Date.distantPast
            _birth = Published(initialValue: known.timeIntervalSince1970 > -2_208_988_800 ? known : nil)
        }
        if let list = store.stringArray(forKey: "rpt.hidden") {
            hidden = Set(list.compactMap { RptShow(rawValue: $0) })
        } else {
            hidden = [.cycles]
        }
        pdfHidden = Set((store.stringArray(forKey: "rpt.pdfHidden") ?? []).compactMap { RptPdfPart(rawValue: $0) })
        var g = RptGoals()
        if store.object(forKey: "rpt.goalRange") != nil {
            g.minInRange = store.double(forKey: "rpt.goalRange")
            g.maxLow = store.double(forKey: "rpt.goalLow")
        }
        goals = g
    }

    var patient: String {
        var parts: [String] = []
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.isEmpty { parts.append(clean) }
        if let b = birth {
            parts.append(lang.t("дата на раждане", "geb.", "born") + " " + RptFmt.birth(b))
        }
        return parts.joined(separator: ", ")
    }

    func shows(_ s: RptShow) -> Bool { !hidden.contains(s) }
}

// MARK: - Loaded days

final class RptModel: ObservableObject {
    @Published private(set) var days: [RptDay] = []
    @Published private(set) var loading = true
    private(set) var context = RptContext()
    private var loadedFrom: Date?
    private var turn = 0

    let resolver: Resolver

    init(resolver: Resolver) { self.resolver = resolver }

    /// Loads everything from this day until today, at least five weeks.
    @MainActor func ensure(from first: Date, force: Bool = false) async {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let usual = cal.date(byAdding: .day, value: -35, to: today) ?? today
        let start = min(cal.startOfDay(for: first), usual, loadedFrom ?? usual)
        if !force, let have = loadedFrom, have <= start { return }
        turn += 1
        let mine = turn
        loading = true
        context = RptContext.make(resolver)
        let c = context
        let end = cal.date(byAdding: .day, value: 1, to: today) ?? Date()
        let list = await Task.detached(priority: .userInitiated) {
            RptBuilder.build(from: start, to: end, context: c)
        }.value
        guard turn == mine else { return } // a newer request is already running
        days = list
        loadedFrom = start
        loading = false
    }

    func list(_ first: Date, _ last: Date) -> [RptDay] {
        days.filter { $0.date >= first && $0.date <= last }
    }
}

// MARK: - Period

enum RptPeriod: Int, CaseIterable, Identifiable {
    case day
    case week
    case month
    case custom

    var id: Int { rawValue }

    func title(_ l: RptLang) -> String {
        switch self {
        case .day: return l.t("Ден", "Tag", "Day")
        case .week: return l.t("Седмица", "Woche", "Week")
        case .month: return l.t("Месец", "Monat", "Month")
        case .custom: return l.t("По избор", "Auswahl", "Custom")
        }
    }
}

struct RptRange: Equatable {
    var period: RptPeriod = .week
    var anchor: Date = Calendar.current.startOfDay(for: Date())
    /// 14, 30 or 90 days, 0 = own dates
    var length = 14
    var ownFirst: Date = Calendar.current.startOfDay(for: Date().addingTimeInterval(-13 * 86400))

    private static func add(_ d: Date, _ n: Int, _ c: Calendar.Component = .day) -> Date {
        Calendar.current.date(byAdding: c, value: n, to: d) ?? d
    }

    static var today: Date { Calendar.current.startOfDay(for: Date()) }

    var first: Date {
        switch period {
        case .day: return anchor
        case .week: return RptRange.add(anchor, -6)
        case .month: return monthStart
        case .custom: return length == 0 ? min(ownFirst, anchor) : RptRange.add(anchor, 1 - length)
        }
    }

    var last: Date {
        period == .month ? min(RptRange.today, RptRange.add(RptRange.add(monthStart, 1, .month), -1)) : anchor
    }

    var monthStart: Date {
        let cal = Calendar.current
        return cal.date(from: cal.dateComponents([.year, .month], from: anchor)) ?? anchor
    }

    var dayCount: Int { (Calendar.current.dateComponents([.day], from: first, to: last).day ?? 0) + 1 }
    var canMoveForward: Bool { last < RptRange.today }

    mutating func move(_ n: Int) {
        let count = dayCount
        switch period {
        case .day: anchor = RptRange.add(anchor, n)
        case .week: anchor = RptRange.add(anchor, 7 * n)
        case .month: anchor = RptRange.add(monthStart, n, .month)
        case .custom:
            ownFirst = RptRange.add(first, count * n)
            anchor = RptRange.add(anchor, count * n)
        }
        anchor = min(anchor, RptRange.today)
    }

    func title(_ l: RptLang) -> String {
        switch period {
        case .day: return RptFmt.long(anchor, l)
        case .month: return RptFmt.month(monthStart, l)
        default: return RptFmt.range(first, last, l)
        }
    }

    /// Seven days for the strip above a single day.
    var strip: [Date] {
        let back = Calendar.current.dateComponents([.day], from: anchor, to: RptRange.today).day ?? 0
        let end = RptRange.add(RptRange.today, -(back / 7) * 7)
        return (0 ..< 7).map { RptRange.add(end, $0 - 6) }
    }
}

enum RptTab: Int, CaseIterable, Identifiable {
    case overview
    case days
    case pump
    case algorithm
    case profile

    var id: Int { rawValue }

    var symbol: String {
        switch self {
        case .overview: return "chart.pie"
        case .days: return "calendar"
        case .pump: return "candybarphone"
        case .algorithm: return "slider.horizontal.3"
        case .profile: return "person"
        }
    }

    func title(_ l: RptLang) -> String {
        switch self {
        case .overview: return l.t("Преглед", "Übersicht", "Overview")
        case .days: return l.t("Дни", "Tage", "Days")
        case .pump: return l.t("Помпа", "Pumpe", "Pump")
        case .algorithm: return l.t("Алгоритъм", "Algorithmus", "Algorithm")
        case .profile: return l.t("Профил", "Profil", "Profile")
        }
    }

    func headline(_ l: RptLang) -> String {
        self == .overview ? l.t("Отчет", "Bericht", "Report") : title(l)
    }
}

// MARK: - Root

struct RptRootView: View {
    let resolver: Resolver
    @StateObject private var prefs: RptPrefs
    @StateObject private var model: RptModel
    @State private var tab: RptTab = .overview
    @State private var range = RptRange()
    @State private var showFilters = false
    @State private var showExport = false

    init(resolver: Resolver) {
        self.resolver = resolver
        _prefs = StateObject(wrappedValue: RptPrefs(resolver: resolver))
        _model = StateObject(wrappedValue: RptModel(resolver: resolver))
    }

    private var l: RptLang { prefs.lang }
    private var t: RptThemeKind { prefs.theme }

    private var tabs: [RptTab] {
        RptTab.allCases.filter {
            switch $0 {
            case .overview: return true
            case .days: return prefs.shows(.days)
            case .pump: return prefs.shows(.pump)
            case .algorithm: return prefs.shows(.algorithm)
            case .profile: return prefs.shows(.profile)
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if tab != .profile { RptPeriodBar(range: $range, l: l, t: t) }
                if tab != .profile, model.context.insulinFactor != 1 {
                    Text(RptText.realUnits(l)).font(.system(size: 12.5)).foregroundColor(t.secondary)
                }
                content
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 24)
        }
        .refreshable { await model.ensure(from: range.first, force: true) }
        .safeAreaInset(edge: .bottom) { tabBar }
        .navigationTitle(tab.headline(l))
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button { showFilters = true } label: { Image(systemName: "line.3.horizontal.decrease") }
                Button { showExport = true } label: { Image(systemName: "square.and.arrow.up") }
            }
        }
        .rptScreen(t)
        .task(id: range.first) { await model.ensure(from: range.first) }
        .sheet(isPresented: $showFilters) { RptFilterSheet(prefs: prefs) }
        .sheet(isPresented: $showExport) { RptExportSheet(prefs: prefs, model: model, range: range) }
        .onChange(of: prefs.u200) { Task { await model.ensure(from: range.first, force: true) } }
        .onChange(of: prefs.hidden) {
            if !tabs.contains(tab) { tab = .overview }
        }
    }

    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(tabs) { item in
                Button { tab = item } label: {
                    VStack(spacing: 3) {
                        Image(systemName: item.symbol).font(.system(size: 19, weight: .medium)).frame(height: 24)
                        Text(item.title(l)).font(.system(size: 10.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .foregroundColor(item == tab ? t.accent : t.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(item == tab ? Color.gray.opacity(0.22) : Color.clear))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .rptGlass()
        .padding(.horizontal, 14)
        .padding(.bottom, 4)
    }

    @ViewBuilder private var content: some View {
        let days = model.list(range.first, range.last)
        if tab == .profile {
            RptProfileTab(prefs: prefs, resolver: resolver)
        } else if days.isEmpty, model.loading {
            ProgressView().padding(.top, 60)
        } else if tab == .days {
            RptDaysTab(prefs: prefs, model: model, range: $range, days: days)
        } else if !days.contains(where: { $0.hasData }) {
            RptMessage(text: RptText.noData(l), t: t)
        } else {
            switch tab {
            case .pump: RptPumpTab(prefs: prefs, days: days, resolver: resolver)
            case .algorithm: RptAlgorithmTab(prefs: prefs, days: days, single: range.period == .day)
            default: RptOverviewTab(prefs: prefs, days: days)
            }
        }
    }
}

struct RptMessage: View {
    let text: String
    let t: RptThemeKind

    var body: some View {
        Text(text).font(.subheadline).foregroundColor(t.secondary).padding(16).rptCard(t)
    }
}

// MARK: - Period bar

struct RptPeriodBar: View {
    @Binding var range: RptRange
    let l: RptLang
    let t: RptThemeKind

    var body: some View {
        VStack(spacing: 10) {
            Picker("", selection: $range.period) {
                ForEach(RptPeriod.allCases) { Text($0.title(l)).tag($0) }
            }
            .pickerStyle(.segmented)
            RptStepper(title: range.title(l), forward: range.canMoveForward, t: t) { range.move($0) }
            if range.period == .custom { custom }
        }
    }

    private var custom: some View {
        VStack(spacing: 10) {
            Picker("", selection: $range.length) {
                ForEach([14, 30, 90], id: \.self) { Text("\($0) " + l.t("дни", "Tage", "days")).tag($0) }
                Text(l.t("Дати", "Daten", "Dates")).tag(0)
            }
            .pickerStyle(.segmented)
            if range.length == 0 {
                HStack {
                    DatePicker("", selection: day($range.ownFirst), in: ...range.anchor, displayedComponents: .date).labelsHidden()
                    Spacer()
                    DatePicker("", selection: day($range.anchor), in: ...Date(), displayedComponents: .date).labelsHidden()
                }
                .environment(\.locale, l.locale)
            }
        }
    }

    private func day(_ b: Binding<Date>) -> Binding<Date> {
        Binding(get: { b.wrappedValue }, set: { b.wrappedValue = Calendar.current.startOfDay(for: $0) })
    }
}

/// ‹ title › with large touch areas
struct RptStepper: View {
    let title: String
    let forward: Bool
    let t: RptThemeKind
    let move: (Int) -> Void

    var body: some View {
        HStack {
            Button { move(-1) } label: { arrow("chevron.left") }
            Spacer()
            Text(title).font(.system(size: 17, weight: .semibold)).foregroundColor(t.label).lineLimit(1).minimumScaleFactor(0.7)
            Spacer()
            Button { move(1) } label: { arrow("chevron.right") }
                .disabled(!forward)
                .opacity(forward ? 1 : 0.3)
        }
    }

    private func arrow(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 18, weight: .semibold))
            .foregroundColor(t.accent)
            .frame(width: 44, height: 36)
            .contentShape(Rectangle())
    }
}

// MARK: - Small parts

struct RptRow: View {
    let title: String
    let value: String
    let t: RptThemeKind
    var last = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).foregroundColor(t.label)
                Spacer(minLength: 12)
                Text(value).foregroundColor(t.secondary).multilineTextAlignment(.trailing)
            }
            .font(.system(size: 15.5))
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            if !last { Rectangle().fill(t.line).frame(height: 0.5).padding(.leading, 16) }
        }
    }
}

struct RptRows: View {
    let rows: [(String, String)]
    let t: RptThemeKind

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                RptRow(title: r.0, value: r.1, t: t, last: i == rows.count - 1)
            }
        }
        .rptCard(t)
    }
}

struct RptCaption: View {
    let text: String
    let t: RptThemeKind

    var body: some View {
        Text(text)
            .font(.system(size: 14.5, weight: .semibold))
            .foregroundColor(t.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, -5)
    }
}

struct RptEventRow: View {
    let color: Color
    let title: String
    let detail: String
    let time: String
    let t: RptThemeKind
    var link = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 11) {
                Circle().fill(color).frame(width: 11, height: 11).padding(.top, 5)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 15.5, weight: .medium)).foregroundColor(t.label)
                    if !detail.isEmpty { Text(detail).font(.system(size: 12.5)).foregroundColor(t.secondary) }
                }
                Spacer(minLength: 6)
                Text(time).font(.system(size: 14)).monospacedDigit().foregroundColor(t.secondary)
                if link {
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundColor(t.secondary)
                        .padding(.top, 3)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            Rectangle().fill(t.line).frame(height: 0.5).padding(.leading, 38)
        }
        .contentShape(Rectangle())
        .multilineTextAlignment(.leading)
    }
}

// MARK: - Overview

struct RptOverviewTab: View {
    @ObservedObject var prefs: RptPrefs
    let days: [RptDay]

    private var l: RptLang { prefs.lang }
    private var t: RptThemeKind { prefs.theme }

    var body: some View {
        let a = RptAverage(days)
        if prefs.shows(.range) { rangeCard(a) }
        if prefs.shows(.goals), a.glucoseDays > 0 { goalsCard(a) }
        if !rows(a).isEmpty { RptRows(rows: rows(a), t: t) }
        if a.stat.samples > 0 { typicalCard(a) }
    }

    private func rangeCard(_ a: RptAverage) -> some View {
        let z = a.stat.rounded
        let names = RptText.zoneNames(l)
        let ranges = RptText.zoneRanges(prefs.mmol, l)
        let ink = t.ink
        let inside = l.t("в диапазон", "im Bereich", "in range")
        return VStack(spacing: 10) {
            RptCanvas { pen, size in
                let x = Double(size.width) / 2
                pen.ring(x, 80, 68, 18, a.stat.zones, ink)
                pen.text("\(z[2])%", x, 90, 34, .bold, ink.label, .center)
                pen.text(inside, x, 108, 12.5, .regular, ink.secondary, .center)
            }
            .frame(height: 162)
            ForEach(0 ..< 5, id: \.self) { i in
                HStack(spacing: 9) {
                    Circle().fill(Color(ink.zones[i])).frame(width: 10, height: 10)
                    Text(names[i]).foregroundColor(t.label)
                    Spacer()
                    Text(ranges[i]).font(.system(size: 13)).foregroundColor(t.secondary)
                    Text("\(z[i])%").fontWeight(.semibold).foregroundColor(t.label).frame(width: 46, alignment: .trailing)
                }
                .font(.system(size: 15))
            }
        }
        .padding(16)
        .rptCard(t)
    }

    private func goalsCard(_ a: RptAverage) -> some View {
        let shown = days.filter { $0.stat.samples > 0 }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(a.goalDays(prefs.goals))").font(.system(size: 36, weight: .bold)).foregroundColor(Color(t.ink.scoreText[2]))
                Text(l.t("от \(a.glucoseDays) дни в целта", "von \(a.glucoseDays) Tagen im Ziel", "of \(a.glucoseDays) days on target"))
                    .font(.system(size: 15, weight: .medium)).foregroundColor(t.label)
                Spacer()
                if let best = a.bestDay, shown.count > 1 {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(l.t("Най-добър ден", "Bester Tag", "Best day")).font(.system(size: 11.5)).foregroundColor(t.secondary)
                        Text(RptFmt.short(best.date, l) + " · " + RptFmt.num(best.stat.inRange, 0, l) + "%")
                            .font(.system(size: 15.5, weight: .semibold)).foregroundColor(t.label)
                    }
                }
            }
            if shown.count <= 7 {
                HStack(spacing: 0) {
                    ForEach(shown) { d in
                        VStack(spacing: 5) {
                            RptFace(score: d.stat.score(prefs.goals), theme: t)
                            Text(RptFmt.short(d.date, l)).font(.system(size: 11)).foregroundColor(t.secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 10), spacing: 6) {
                    ForEach(shown) { d in RptFace(score: d.stat.score(prefs.goals), theme: t, size: 22) }
                }
            }
            Text(RptText.goal(prefs.goals, l)).font(.system(size: 12)).foregroundColor(t.secondary)
        }
        .padding(16)
        .rptCard(t)
    }

    private func rows(_ a: RptAverage) -> [(String, String)] {
        let daily = days.count > 1 ? " " + l.t("на ден", "pro Tag", "per day") : ""
        var out: [(String, String)] = []
        if a.stat.samples > 0 {
            out.append((
                l.t("Средна глюкоза", "Mittlere Glukose", "Average glucose"),
                RptFmt.glucose(a.stat.avg, mmol: prefs.mmol, l) + " " + RptFmt.unit(prefs.mmol)
            ))
            out.append(("GMI", RptFmt.num(a.stat.gmi, 1, l) + "%"))
            out.append((l.t("Вариация CV", "Variation CV", "Variation CV"), RptFmt.num(a.stat.cv, 0, l) + "%"))
        }
        if prefs.shows(.food) {
            out.append((l.t("Въглехидрати", "Kohlenhydrate", "Carbs") + daily, RptFmt.num(a.carbs, 0, l) + " g"))
            out.append((l.fpu + daily, RptFmt.num(a.fpu, 1, l) + " = " + RptFmt.num(a.fpuGrams, 0, l) + " g"))
        }
        func u(_ v: Double?) -> String { v.map { RptFmt.num($0, 1, l) + " U" } ?? "-" }
        if prefs.shows(.insulin) {
            out.append((l.t("Болуси", "Boli", "Boluses") + daily, u(a.bolus)))
            out.append(("SMB" + daily, u(a.smb)))
        }
        if prefs.shows(.basal) { out.append((l.t("Базал", "Basal", "Basal") + daily, u(a.basal))) }
        if prefs.shows(.insulin), prefs.shows(.basal) {
            out.append((l.t("Общо инсулин", "Insulin gesamt", "Total insulin") + daily, u(a.total)))
        }
        return out
    }

    private func typicalCard(_ a: RptAverage) -> some View {
        let ink = t.ink
        let mmol = prefs.mmol
        let lang = l
        return VStack(alignment: .leading, spacing: 8) {
            Text(l.t("Типичен ден", "Typischer Tag", "Typical day")).font(.system(size: 16, weight: .semibold)).foregroundColor(t.label)
            RptCanvas { pen, size in
                let w = Double(size.width) - 40
                pen.grid(28, 0, w, 130, ink, step: 6)
                let toY = pen.typical(a, 28, 0, w, 130, ink)
                for v in [70.0, 180.0] {
                    pen.text(RptFmt.glucose(v, mmol: mmol, lang), 24, toY(v) + 4, 10, .regular, ink.secondary, .right)
                }
                pen.hours(28, 146, w, ink, step: 6, size: 10.5)
            }
            .frame(height: 150)
        }
        .padding(16)
        .rptCard(t)
    }
}

// MARK: - Days

struct RptDaysTab: View {
    @ObservedObject var prefs: RptPrefs
    @ObservedObject var model: RptModel
    @Binding var range: RptRange
    let days: [RptDay]

    private var l: RptLang { prefs.lang }
    private var t: RptThemeKind { prefs.theme }

    var body: some View {
        switch range.period {
        case .day:
            strip
            if let d = days.first {
                RptDayDetail(prefs: prefs, model: model, day: d)
            }
        case .month:
            calendar
            monthSummary
        default:
            if days.count > 14 { weeks } else { list }
        }
    }

    private func open(_ d: Date) {
        range.anchor = d
        range.period = .day
    }

    private var strip: some View {
        HStack(spacing: 0) {
            ForEach(range.strip, id: \.self) { date in stripCell(date) }
        }
    }

    private func stripCell(_ date: Date) -> some View {
        let selected = date == range.anchor
        let marked: Color = t == .color ? Color.black : Color.white
        return Button { range.anchor = date } label: {
            VStack(spacing: 3) {
                Text(RptFmt.weekday(date, l)).font(.system(size: 11.5)).foregroundColor(selected ? marked : t.secondary)
                Text(RptFmt.dayNumber(date)).font(.system(size: 16, weight: .semibold))
                    .foregroundColor(selected ? marked : t.label)
                if let d = model.list(date, date).first, d.stat.samples > 0, prefs.shows(.goals) {
                    RptFace(score: d.stat.score(prefs.goals), theme: t, size: 17)
                } else {
                    Color.clear.frame(width: 17, height: 17)
                }
            }
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(selected ? t.accent : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var list: some View {
        VStack(spacing: 0) {
            ForEach(days.reversed()) { d in
                Button { open(d.date) } label: {
                    RptCurveRow(
                        title: RptFmt.short(d.date, l), carbs: d.carbs, fpu: d.fpu, stat: d.stat, day: d, average: nil, prefs: prefs
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .rptCard(t)
    }

    @ViewBuilder private var weeks: some View {
        RptCaption(text: l.t("По седмици, средно на ден", "Nach Wochen, Mittel pro Tag", "By week, average per day"), t: t)
        VStack(spacing: 0) {
            ForEach(RptWeek.split(days)) { w in
                Button {
                    range.anchor = w.last
                    range.period = .week
                } label: {
                    RptCurveRow(
                        title: RptFmt.range(w.first, w.last, l, short: true), carbs: w.average.carbs, fpu: w.average.fpu,
                        stat: w.average.stat, day: nil, average: w.average, prefs: prefs
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .rptCard(t)
    }

    private var calendar: some View {
        let cal = Calendar.current
        let first = range.monthStart
        // Monday first
        let offset = (cal.component(.weekday, from: first) + 5) % 7
        let count = cal.range(of: .day, in: .month, for: first)?.count ?? 30
        let monday = Date(timeIntervalSince1970: 4 * 86400 + 43200)
        return VStack(spacing: 10) {
            HStack(spacing: 0) {
                ForEach(0 ..< 7, id: \.self) { i in
                    Text(RptFmt.weekday(monday.addingTimeInterval(Double(i) * 86400), l))
                        .font(.system(size: 12, weight: .medium)).foregroundColor(t.secondary).frame(maxWidth: .infinity)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 10) {
                ForEach(0 ..< (offset + count), id: \.self) { i in
                    if i < offset { Color.clear.frame(height: 1) } else {
                        cell(cal.date(byAdding: .day, value: i - offset, to: first) ?? first)
                    }
                }
            }
        }
        .padding(14)
        .rptCard(t)
    }

    private func cell(_ date: Date) -> some View {
        let day = days.first { $0.date == date }
        return Button { open(date) } label: {
            VStack(spacing: 3) {
                if let d = day, d.stat.samples > 0 {
                    RptFace(score: d.stat.score(prefs.goals), theme: t)
                } else {
                    Circle().stroke(t.secondary.opacity(0.35), lineWidth: 1).frame(width: 31, height: 31)
                }
                Text(RptFmt.dayNumber(date)).font(.system(size: 11.5)).foregroundColor(t.secondary)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(date > RptRange.today)
    }

    @ViewBuilder private var monthSummary: some View {
        let a = RptAverage(days)
        if a.glucoseDays > 0 {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(a.goalDays(prefs.goals))").font(.system(size: 34, weight: .bold)).foregroundColor(Color(t.ink.scoreText[2]))
                    Text(l.t("от \(a.glucoseDays) дни в целта", "von \(a.glucoseDays) Tagen im Ziel", "of \(a.glucoseDays) days on target"))
                        .font(.system(size: 15, weight: .medium)).foregroundColor(t.label)
                }
                if let best = a.bestDay {
                    let name = l.t("Най-добър ден", "Bester Tag", "Best day")
                    Text("\(name): \(RptFmt.short(best.date, l)) · \(RptFmt.num(best.stat.inRange, 0, l))%")
                        .font(.system(size: 13)).foregroundColor(t.secondary)
                }
            }
            .padding(16)
            .rptCard(t)
        }
    }
}

/// One day or one average week in a list.
struct RptCurveRow: View {
    let title: String
    let carbs: Double
    let fpu: Double
    let stat: RptStat
    let day: RptDay?
    let average: RptAverage?
    @ObservedObject var prefs: RptPrefs

    var body: some View {
        let t = prefs.theme
        let l = prefs.lang
        let ink = t.ink
        let food = prefs.shows(.food)
        let doses = prefs.shows(.insulin)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 14, weight: .semibold)).foregroundColor(t.label).lineLimit(2)
                    if food {
                        Text(RptFmt.num(carbs, 0, l) + " g").font(.system(size: 11.5)).foregroundColor(t.secondary)
                        Text(RptFmt.num(fpu, 1, l) + " " + l.fpu).font(.system(size: 11.5)).foregroundColor(t.secondary)
                    }
                }
                .frame(width: day == nil ? 88 : 56, alignment: .leading)
                RptCanvas { pen, size in
                    let w = Double(size.width)
                    if let a = average {
                        _ = pen.typical(a, 0, 4, w, 46, ink, outer: false, width: 1.7)
                    } else if let d = day {
                        let toY = pen.glucose(0, 8, w, 42, d.points, ink, width: 1.7)
                        if food {
                            pen.dots(d, 0, w, toY, ink, scale: 0.6)
                            for m in d.meals { pen.circle(max(3, d.fraction(m.date) * w), 4, 3, ink.meal) }
                        }
                        if doses {
                            for i in d.insulin where i.kind != .smb {
                                let h = min(12, 3 + i.units)
                                pen.rect(d.fraction(i.date) * w - 1.4, 58 - h, 2.8, h, ink.bolus, r: 1)
                            }
                        }
                    }
                }
                .frame(height: 58)
                if stat.samples > 0 {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(RptFmt.num(stat.inRange, 0, l) + "%").font(.system(size: 15.5, weight: .semibold)).foregroundColor(t.label)
                        Text("Ø " + RptFmt.glucose(stat.avg, mmol: prefs.mmol, l)).font(.system(size: 11.5)).foregroundColor(t.secondary)
                    }
                    .fixedSize()
                    if prefs.shows(.goals) { RptFace(score: stat.score(prefs.goals), theme: t, size: 22) }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            Rectangle().fill(t.line).frame(height: 0.5).padding(.leading, 14)
        }
        .contentShape(Rectangle())
    }
}

// MARK: - One day

struct RptDayDetail: View {
    @ObservedObject var prefs: RptPrefs
    @ObservedObject var model: RptModel
    let day: RptDay

    private var l: RptLang { prefs.lang }
    private var t: RptThemeKind { prefs.theme }

    private struct Entry: Identifiable {
        let id: Int
        let date: Date
        let color: Color
        let title: String
        let detail: String
        let meal: RptMeal?
    }

    var body: some View {
        if day.hasData {
            chartCard
            if !day.meals.isEmpty, prefs.shows(.food) || prefs.shows(.micros) { foodLink }
            if !entries.isEmpty { eventCard }
        } else {
            RptMessage(text: RptText.noData(l), t: t)
        }
    }

    private var tiles: [(String, String, Color)] {
        var out: [(String, String, Color)] = []
        if day.stat.samples > 0 {
            out.append((
                RptFmt.num(day.stat.inRange, 0, l) + "%", l.t("в диап.", "im Ber.", "in range"),
                Color(t.ink.scoreText[day.stat.score(prefs.goals)])
            ))
            out.append((RptFmt.glucose(day.stat.avg, mmol: prefs.mmol, l), l.t("средна", "Mittel", "average"), t.label))
        }
        if prefs.shows(.food) {
            out.append((RptFmt.num(day.carbs, 0, l) + " g", l.t("въглехидр.", "KH", "carbs"), t.label))
            out.append((RptFmt.num(day.fpu, 1, l), l.fpu, t.label))
        }
        if prefs.shows(.insulin) {
            let sum = prefs.shows(.basal) ? day.insulinTotal : day.bolusTotal.map { $0 + (day.smbTotal ?? 0) }
            out.append((sum.map { RptFmt.num($0, 1, l) + " U" } ?? "-", l.t("инсулин", "Insulin", "insulin"), t.label))
        }
        return out
    }

    private var chartCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(tiles.enumerated()), id: \.offset) { i, tile in
                    if i > 0 { Spacer(minLength: 4) }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(tile.0).font(.system(size: 18, weight: .bold)).foregroundColor(tile.2)
                        Text(tile.1).font(.system(size: 11.5)).foregroundColor(t.secondary)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                }
            }
            RptDayChart(day: day, prefs: prefs).frame(height: prefs.shows(.basal) ? 236 : 200)
        }
        .padding(16)
        .rptCard(t)
    }

    private var foodLink: some View {
        NavigationLink {
            RptFoodView(prefs: prefs, model: model, date: day.date)
        } label: {
            HStack {
                Text(l.t("Храна за деня", "Essen am Tag", "Food of the day")).foregroundColor(t.label)
                Spacer()
                Text(RptFmt.num(day.kcal, 0, l) + " kcal").foregroundColor(t.secondary)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundColor(t.secondary)
            }
            .font(.system(size: 15.5))
            .padding(16)
            .contentShape(Rectangle())
            .rptCard(t)
        }
        .buttonStyle(.plain)
    }

    private func mealDetail(_ m: RptMeal) -> String {
        func g(_ v: Double?) -> String { v.map { RptFmt.glucose($0, mmol: prefs.mmol, l) } ?? "-" }
        var first = RptFmt.num(m.carbs, 0, l) + " g " + l.carbsShort + " + " + RptFmt.num(m.fpu, 1, l) + " " + l.fpu
        if prefs.shows(.insulin) {
            let bolus = l.t("болус", "Bolus", "bolus")
            first += " · \(bolus) \(RptFmt.num(m.bolus, 1, l)) U, SMB \(RptFmt.num(m.smb3h, 1, l)) U"
        }
        let peak = l.t("връх", "Spitze", "peak")
        let after = l.t("след 3 ч", "nach 3 Std.", "after 3 h")
        return first + "\n\(g(m.before)) → \(peak) \(g(m.peak)) → \(after) \(g(m.after3h))"
    }

    private var entries: [Entry] {
        var raw: [(Date, Color, String, String, RptMeal?)] = []
        let ink = t.ink
        if prefs.shows(.food) {
            for m in day.meals {
                raw.append((m.date, Color(ink.meal), m.kind.title(l) + (m.note.isEmpty ? "" : ": " + m.note), mealDetail(m), m))
            }
        }
        if prefs.shows(.insulin) {
            for i in day.insulin where i.kind == .external {
                raw.append((
                    i.date, Color(ink.bolus), l.t("Външен инсулин", "Externes Insulin", "External insulin"),
                    RptFmt.num(i.units, 1, l) + " U", nil
                ))
            }
        }
        if prefs.shows(.pump) {
            for e in day.events {
                raw.append((e.date, Color(RptText.eventColor(e.kind, ink)), e.kind.eventTitle(l), e.detail(l), nil))
            }
        }
        if prefs.shows(.algorithm) {
            for o in day.overrides {
                let target = o.target.map { " · " + l.t("цел", "Ziel", "target") + " " + RptFmt.glucose($0, mmol: prefs.mmol, l) } ?? ""
                raw.append((
                    o.start, Color(ink.smb), "Override: " + o.title(l), RptFmt.duration(o.end.timeIntervalSince(o.start), l) + target, nil
                ))
            }
            for v in day.targets {
                raw.append((
                    v.start, Color(ink.bolus),
                    l.t("Временна цел", "Temporäres Ziel", "Temp target") + " " + RptFmt.glucose(v.target, mmol: prefs.mmol, l),
                    RptFmt.duration(v.end.timeIntervalSince(v.start), l), nil
                ))
            }
        }
        return raw.sorted { $0.0 < $1.0 }.enumerated().map { i, r in
            Entry(id: i, date: r.0, color: r.1, title: r.2, detail: r.3, meal: r.4)
        }
    }

    private var eventCard: some View {
        VStack(spacing: 0) {
            ForEach(entries) { e in
                if let m = e.meal {
                    NavigationLink {
                        RptMealView(prefs: prefs, day: day, next: nextDay, meal: m, person: model.context.person)
                    } label: {
                        RptEventRow(color: e.color, title: e.title, detail: e.detail, time: RptFmt.time(e.date), t: t, link: true)
                    }
                    .buttonStyle(.plain)
                } else {
                    RptEventRow(color: e.color, title: e.title, detail: e.detail, time: RptFmt.time(e.date), t: t)
                }
            }
        }
        .rptCard(t)
    }

    private var nextDay: RptDay? { model.days.first { $0.date == day.end } }
}

struct RptDayChart: View {
    let day: RptDay
    @ObservedObject var prefs: RptPrefs

    var body: some View {
        let ink = prefs.theme.ink
        let l = prefs.lang
        let mmol = prefs.mmol
        let food = prefs.shows(.food)
        let doses = prefs.shows(.insulin)
        let basal = prefs.shows(.basal)
        let pump = prefs.shows(.pump)
        let plans = prefs.shows(.algorithm)
        let d = day
        RptCanvas { pen, size in
            let x = 28.0
            let w = Double(size.width) - x - 6
            pen.grid(x, 0, w, 182, ink, step: 6)
            let toY = pen.glucose(x, 24, w, 112, d.points, ink, width: 2.4)
            for v in [70.0, 180.0] {
                pen.text(RptFmt.glucose(v, mmol: mmol, l), x - 4, toY(v) + 4, 10, .regular, ink.secondary, .right)
            }
            if food { pen.dots(d, x, w, toY, ink) }
            if plans { pen.plans(d, x, 24, w, toY, ink, l) }
            if doses {
                for i in d.insulin {
                    let at = x + d.fraction(i.date) * w
                    if i.kind == .smb {
                        let h = min(26, max(3, i.units * 20))
                        pen.rect(at - 1, 182 - h, 2, h, ink.smb, r: 0.8)
                    } else {
                        let h = min(36, max(4, i.units * 4.5))
                        pen.rect(at - 2.5, 182 - h, 5, h, ink.bolus, r: 1.5)
                    }
                }
            }
            if food {
                for m in d.meals {
                    let at = x + d.fraction(m.date) * w
                    pen.circle(at, 11, 10.5, ink.meal)
                    pen.text(RptFmt.num(m.carbs, 0, l), at, 15, 10.5, .bold, ink.mealText, .center)
                }
            }
            if pump {
                for e in d.events where e.kind.isError || e.kind == .suspend {
                    pen.triangle(x + d.fraction(e.date) * w, 138, 10, e.kind == .occlusion ? ink.error : ink.secondary)
                }
            }
            var base = 182.0
            if basal, !d.basalRates.isEmpty {
                base = 216
                let scale = 28 / max(1.5, d.basalRates.max() ?? 1.5)
                var points = [CGPoint(x: x, y: base)]
                for (i, r) in d.basalRates.enumerated() {
                    points.append(CGPoint(x: x + Double(i) / 288 * w, y: base - r * scale))
                    points.append(CGPoint(x: x + Double(i + 1) / 288 * w, y: base - r * scale))
                }
                points.append(CGPoint(x: x + Double(d.basalRates.count) / 288 * w, y: base))
                pen.path(points, stroke: ink.basal, width: 0.8, fill: ink.basalFill)
            }
            pen.hours(x, base + 15, w, ink, step: 6, size: 10.5)
        }
    }
}

// MARK: - One meal

struct RptMealView: View {
    @ObservedObject var prefs: RptPrefs
    let day: RptDay
    let next: RptDay?
    let meal: RptMeal
    let person: RptPerson

    private var l: RptLang { prefs.lang }
    private var t: RptThemeKind { prefs.theme }

    private func g(_ v: Double?) -> String {
        v.map { RptFmt.glucose($0, mmol: prefs.mmol, l) + " " + RptFmt.unit(prefs.mmol) } ?? "-"
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if !meal.note.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(l.t("Бележка", "Notiz", "Note")).font(.system(size: 13)).foregroundColor(t.secondary)
                        Text(meal.note).font(.system(size: 19, weight: .semibold)).foregroundColor(t.label)
                    }
                    .padding(16)
                    .rptCard(t)
                }
                RptMacros(
                    carbs: meal.carbs, fat: meal.fat, protein: meal.protein, fiber: meal.fiber, fpu: meal.fpu,
                    fpuGrams: meal.fpuGrams, kcal: meal.kcal, l: l, t: t
                )
                chart
                RptRows(rows: rows, t: t)
                if prefs.shows(.micros), !meal.micros.isEmpty {
                    ForEach([RptNutrients.vitamins, RptNutrients.minerals], id: \.self) { list in
                        let present = list.filter { (meal.micros[$0] ?? 0) > 0 }
                        if !present.isEmpty {
                            RptMicroCard(list: present, amounts: meal.micros, person: person, l: l, t: t)
                        }
                    }
                }
            }
            .padding(16)
        }
        .navigationTitle(meal.kind.title(l))
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Text(RptFmt.short(meal.date, l) + ", " + RptFmt.time(meal.date)).font(.system(size: 14)).foregroundColor(t.secondary)
            }
        }
        .rptScreen(t)
    }

    private var rows: [(String, String)] {
        var out: [(String, String)] = []
        if prefs.shows(.insulin) {
            out.append((l.t("Болус", "Bolus", "Bolus"), RptFmt.num(meal.bolus, 1, l) + " U"))
            out.append((l.t("SMB до 3 часа", "SMB bis 3 Stunden", "SMB within 3 hours"), RptFmt.num(meal.smb3h, 1, l) + " U"))
        }
        out.append((l.t("Глюкоза преди", "Glukose vorher", "Glucose before"), g(meal.before)))
        out.append((l.t("Връх", "Spitze", "Peak"), g(meal.peak)))
        out.append((l.t("След 3 часа", "Nach 3 Stunden", "After 3 hours"), g(meal.after3h)))
        return out
    }

    private var chart: some View {
        let ink = t.ink
        let lang = l
        let mmol = prefs.mmol
        let start = meal.date.addingTimeInterval(-1800)
        let length = 5.5 * 3600
        let doses = prefs.shows(.insulin)
        let at: (Date) -> Double = { $0.timeIntervalSince(start) / length }
        let readings = day.glucose + (next?.glucose ?? [])
        let points = readings.map { (at($0.date), $0.mgdl) }.filter { $0.0 >= 0 && $0.0 <= 1 }
        let insulin = (day.insulin + (next?.insulin ?? [])).filter { at($0.date) >= 0 && at($0.date) <= 1 }
        let dots = (day.dots + (next?.dots ?? [])).filter { at($0.date) >= 0 && at($0.date) <= 1 }
        let mealAt = at(meal.date)
        return VStack(alignment: .leading, spacing: 8) {
            Text(l.t("Какво стана след това", "Was danach geschah", "What happened next"))
                .font(.system(size: 16, weight: .semibold)).foregroundColor(t.label)
            RptCanvas { pen, size in
                let x = 28.0
                let w = Double(size.width) - x - 14
                let toY = pen.glucose(x, 4, w, 126, points, ink, width: 2.6, gap: 0.08)
                for v in [70.0, 180.0] {
                    pen.text(RptFmt.glucose(v, mmol: mmol, lang), x - 4, toY(v) + 4, 10, .regular, ink.secondary, .right)
                }
                for k in 0 ... 5 {
                    let px = x + (mealAt + Double(k) * 3600 / length) * w
                    pen.line(px, 0, px, 130, ink.line, 0.5)
                    let text = k == 0 ? lang.t("ядене", "Essen", "meal") : "+\(k) " + lang.t("ч", "Std.", "h")
                    pen.text(text, px, 146, 10.5, .regular, ink.secondary, .center)
                }
                for d in dots {
                    let f = at(d.date)
                    guard let near = points.min(by: { abs($0.0 - f) < abs($1.0 - f) }) else { continue }
                    pen.circle(x + f * w, toY(near.1) + 13, (4 + d.grams * 0.5) / 2, ink.fpu, stroke: ink.label)
                }
                if doses {
                    for i in insulin {
                        let px = x + at(i.date) * w
                        if i.kind == .smb {
                            let h = min(30, max(3, i.units * 24))
                            pen.rect(px - 1.5, 130 - h, 3, h, ink.smb, r: 1)
                        } else {
                            let h = min(44, max(4, i.units * 6))
                            pen.rect(px - 3, 130 - h, 6, h, ink.bolus, r: 2)
                        }
                    }
                }
            }
            .frame(height: 150)
        }
        .padding(16)
        .rptCard(t)
    }
}

struct RptMacros: View {
    let carbs: Double
    let fat: Double
    let protein: Double
    let fiber: Double
    let fpu: Double
    let fpuGrams: Double
    let kcal: Double
    let l: RptLang
    let t: RptThemeKind

    private var items: [(String, String)] {
        [
            (RptFmt.num(carbs, 0, l) + " g", l.t("въглехидрати", "Kohlenhydrate", "carbs")),
            (RptFmt.num(fat, 0, l) + " g", l.t("мазнини", "Fett", "fat")),
            (RptFmt.num(protein, 0, l) + " g", l.t("белтъчини", "Eiweiß", "protein")),
            (RptFmt.num(fiber, 0, l) + " g", l.t("фибри", "Ballaststoffe", "fiber")),
            (RptFmt.num(fpu, 1, l), "\(l.fpu) = \(RptFmt.num(fpuGrams, 0, l)) g \(l.carbsShort)"),
            (RptFmt.num(kcal, 0, l), "kcal")
        ]
    }

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 3), alignment: .leading, spacing: 14) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, i in
                VStack(alignment: .leading, spacing: 2) {
                    Text(i.0).font(.system(size: 22, weight: .bold)).foregroundColor(t.label)
                    Text(i.1).font(.system(size: 12.5)).foregroundColor(t.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }
        }
        .padding(16)
        .rptCard(t)
    }
}

struct RptMicroCard: View {
    let list: [MicroNutrient]
    let amounts: [MicroNutrient: Double]
    let person: RptPerson
    let l: RptLang
    let t: RptThemeKind

    var body: some View {
        let vitamins = list.first.map { RptNutrients.vitamins.contains($0) } ?? true
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text(vitamins ? l.t("Витамини", "Vitamine", "Vitamins") : l.t("Минерали", "Mineralstoffe", "Minerals"))
                    .font(.system(size: 16, weight: .semibold)).foregroundColor(t.label)
                Spacer()
                Text(l.t("от дневната нужда", "vom Tagesbedarf", "of daily needs")).font(.system(size: 12.5)).foregroundColor(t.secondary)
            }
            ForEach(list) { n in line(n) }
        }
        .padding(16)
        .rptCard(t)
    }

    private func line(_ n: MicroNutrient) -> some View {
        let amount = amounts[n] ?? 0
        let r = person.reference(n)
        let percent = r.value > 0 ? amount / r.value * 100 : 0
        return VStack(spacing: 5) {
            HStack {
                Text(RptNutrients.name(n, l)).font(.system(size: 14.5, weight: .medium)).foregroundColor(t.label)
                Spacer()
                Text(RptFmt.num(percent, 0, l) + "%").font(.system(size: 14.5, weight: .semibold)).foregroundColor(t.label)
                Text(RptNutrients.amount(amount, l) + " " + r.unit).font(.system(size: 13)).foregroundColor(t.secondary)
                    .frame(width: 74, alignment: .trailing)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.gray.opacity(0.22))
                    Capsule()
                        .fill(Color(t.ink.levels[RptNutrients.level(n, percent)]))
                        .frame(width: max(6, geo.size.width * CGFloat(min(1, percent / 100))))
                }
            }
            .frame(height: 6)
        }
    }
}

/// Everything that was eaten on one day.
struct RptFoodView: View {
    @ObservedObject var prefs: RptPrefs
    @ObservedObject var model: RptModel
    @State var date: Date

    private var l: RptLang { prefs.lang }
    private var t: RptThemeKind { prefs.theme }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                RptStepper(title: RptFmt.long(date, l), forward: date < RptRange.today, t: t) { n in
                    date = Calendar.current.date(byAdding: .day, value: n, to: date) ?? date
                }
                if let d = model.list(date, date).first, !d.meals.isEmpty {
                    RptMacros(
                        carbs: d.carbs, fat: d.fat, protein: d.protein, fiber: d.fiber, fpu: d.fpu, fpuGrams: d.fpuGrams,
                        kcal: d.kcal, l: l, t: t
                    )
                    if prefs.shows(.micros) {
                        if d.micros.isEmpty {
                            RptMessage(text: RptText.noMicros(l), t: t)
                        } else {
                            RptMicroCard(list: RptNutrients.vitamins, amounts: d.micros, person: model.context.person, l: l, t: t)
                            RptMicroCard(list: RptNutrients.minerals, amounts: d.micros, person: model.context.person, l: l, t: t)
                            Text(RptText.microsNote(l)).font(.footnote).foregroundColor(t.secondary).padding(.horizontal, 16)
                        }
                    }
                } else {
                    RptMessage(text: RptText.noData(l), t: t)
                }
            }
            .padding(16)
        }
        .navigationTitle(l.t("Храна за деня", "Essen am Tag", "Food of the day"))
        .rptScreen(t)
        .task(id: date) { await model.ensure(from: date) }
    }
}

// MARK: - Pump

struct RptPumpTab: View {
    @ObservedObject var prefs: RptPrefs
    let days: [RptDay]
    let resolver: Resolver

    private var l: RptLang { prefs.lang }
    private var t: RptThemeKind { prefs.theme }

    private struct Entry: Identifiable {
        let id: Int
        let event: RptEvent
    }

    var body: some View {
        let a = RptAverage(days)
        HStack(spacing: 20) {
            Image("DanaIPump").resizable().scaledToFit().frame(height: 96)
            VStack(alignment: .leading, spacing: 3) {
                Text("Dana-i").font(.system(size: 24, weight: .bold)).foregroundColor(t.label)
                Text("BLE5").font(.system(size: 14)).foregroundColor(t.secondary)
            }
            Spacer()
        }
        .padding(14)
        .rptCard(t)
        RptCannulaCard(l: l, t: t, resolver: resolver)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            ForEach(RptEventKind.allCases) { k in
                VStack(alignment: .leading, spacing: 4) {
                    Text(k.title(l)).font(.system(size: 12.5)).foregroundColor(t.secondary).lineLimit(1).minimumScaleFactor(0.7)
                    Text("\(a.events(k))").font(.system(size: 30, weight: .bold)).foregroundColor(Color(RptText.eventColor(k, t.ink)))
                }
                .padding(13)
                .rptCard(t)
            }
        }
        list
    }

    @ViewBuilder private var list: some View {
        let events = Array(days.flatMap { $0.events }.sorted { $0.date > $1.date }.prefix(120).enumerated())
            .map { Entry(id: $0.offset, event: $0.element) }
        if events.isEmpty {
            RptMessage(text: l.t("Няма записани събития.", "Keine Ereignisse erfasst.", "No events recorded."), t: t)
        } else {
            LazyVStack(spacing: 0) {
                ForEach(events) { e in
                    RptEventRow(
                        color: Color(RptText.eventColor(e.event.kind, t.ink)), title: e.event.kind.eventTitle(l), detail: e.event.detail(l),
                        time: RptFmt.short(e.event.date, l) + ", " + RptFmt.time(e.event.date), t: t
                    )
                }
            }
            .rptCard(t)
        }
    }
}

// MARK: - Cannula reminder

struct RptCannulaCard: View {
    let l: RptLang
    let t: RptThemeKind
    let resolver: Resolver
    @ObservedObject private var cannula = RptCannula.shared
    @State private var open = false

    init(l: RptLang, t: RptThemeKind, resolver: Resolver) {
        self.l = l
        self.t = t
        self.resolver = resolver
    }

    var body: some View {
        TimelineView(.periodic(from: Date(), by: 60)) { _ in card }
            .onAppear { cannula.refresh(resolver) }
            .sheet(isPresented: $open) { RptCannulaSheet(l: l) }
    }

    private var used: TimeInterval { cannula.changed.map { Date().timeIntervalSince($0) } ?? 0 }

    /// green, yellow for the last six hours, red when the time is over
    private var color: Color {
        guard cannula.changed != nil else { return t.secondary }
        let left = cannula.interval - used
        return Color(left <= 0 ? t.ink.scores[0] : left <= 6 * 3600 ? t.ink.scores[1] : t.ink.scores[2])
    }

    private var detail: String {
        guard let due = cannula.due else {
            return l.t("Още няма записана смяна", "Noch kein Wechsel erfasst", "No change recorded yet")
        }
        let late = used - cannula.interval
        if late > 0 {
            return l.t("Смяната закъснява с ", "Wechsel überfällig seit ", "Change overdue by ") + RptCannula.age(late, l)
        }
        return l.t("Смяна: ", "Wechsel: ", "Change: ") + RptFmt.short(due, l) + ", " + RptFmt.time(due)
    }

    private var card: some View {
        Button { open = true } label: {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 11) {
                    Image(systemName: cannula.on ? "bell.fill" : "bell.slash").font(.system(size: 17)).foregroundColor(color)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(l.t("Канюла", "Katheter", "Cannula")).font(.system(size: 16, weight: .semibold)).foregroundColor(t.label)
                        Text(detail).font(.system(size: 13)).foregroundColor(t.secondary)
                    }
                    Spacer(minLength: 6)
                    if cannula.changed != nil {
                        Text(RptCannula.age(used, l)).font(.system(size: 17, weight: .bold)).foregroundColor(t.label)
                    }
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundColor(t.secondary)
                }
                if cannula.changed != nil {
                    ProgressView(value: min(1, max(0, used / cannula.interval))).tint(color)
                }
            }
            .padding(14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .rptCard(t)
    }
}

struct RptCannulaSheet: View {
    let l: RptLang
    @ObservedObject private var cannula = RptCannula.shared
    @State private var picked = Date()
    @State private var denied = false
    @Environment(\.dismiss) private var dismiss

    init(l: RptLang) { self.l = l }

    private func stamp(_ d: Date) -> String { RptFmt.short(d, l) + ", " + RptFmt.time(d) }

    var body: some View {
        NavigationView {
            Form {
                Section {
                    Toggle(l.t("Подсещай ме за смяна", "An den Wechsel erinnern", "Remind me to change"), isOn: $cannula.on)
                    HStack(spacing: 0) {
                        Picker("", selection: $cannula.days) {
                            ForEach(2 ... 3, id: \.self) { Text("\($0) " + l.t("дни", "Tage", "days")).tag($0) }
                        }
                        .pickerStyle(.wheel)
                        .frame(maxWidth: .infinity)
                        .clipped()
                        Picker("", selection: $cannula.hours) {
                            ForEach(0 ... 23, id: \.self) { Text("\($0) " + l.t("часа", "Std.", "hours")).tag($0) }
                        }
                        .pickerStyle(.wheel)
                        .frame(maxWidth: .infinity)
                        .clipped()
                    }
                    .frame(height: 130)
                    .disabled(!cannula.on)
                    .opacity(cannula.on ? 1 : 0.4)
                } header: {
                    Text(l.t("На колко време", "Wie oft", "How often"))
                } footer: {
                    if denied {
                        Text(l.t(
                            "Известията за iAPS са спрени в Настройки на телефона.",
                            "Mitteilungen für iAPS sind in den iPhone-Einstellungen aus.",
                            "Notifications for iAPS are off in the iPhone settings."
                        )).foregroundColor(.red)
                    } else if let next = cannula.next {
                        Text(l.t("Следващо подсещане: ", "Nächste Erinnerung: ", "Next reminder: ") + stamp(next))
                    }
                }
                Section {
                    Toggle(l.t("Повтаряй на 4 часа", "Alle 4 Stunden wiederholen", "Repeat every 4 hours"), isOn: $cannula.again)
                    Toggle(l.t("Тихо от 22:00 до 07:00", "Ruhe von 22:00 bis 07:00", "Quiet from 22:00 to 07:00"), isOn: $cannula.quiet)
                } footer: {
                    Text(l.t(
                        "Повтаря, докато помпата не запише нова канюла. Ако времето изтича в тихите часове, подсеща вечерта преди това в 21:00.",
                        "Wiederholt, bis die Pumpe einen neuen Katheter meldet. Läuft die Zeit in der Ruhezeit ab, kommt die Erinnerung am Abend davor um 21:00.",
                        "Repeats until the pump reports a new cannula. If the time runs out in the quiet hours, the reminder comes at 21:00 on the evening before."
                    ))
                }
                .disabled(!cannula.on)
                Section {
                    HStack {
                        Text(l.t("Последна смяна", "Letzter Wechsel", "Last change"))
                        Spacer()
                        Text(cannula.changed.map { stamp($0) } ?? "-").foregroundColor(.secondary)
                    }
                    DatePicker(l.t("Сменена на", "Gewechselt am", "Changed at"), selection: $picked, in: ...Date())
                    Button(l.t("Смених я", "Gewechselt", "I changed it")) { cannula.set(min(picked, Date())) }
                } footer: {
                    Text(l.t(
                        "Помпата записва смяната сама, когато запълниш канюлата. Това е само ако не я е записала.",
                        "Die Pumpe meldet den Wechsel selbst, wenn du die Kanüle füllst. Das hier ist nur, falls sie es nicht getan hat.",
                        "The pump reports the change itself when you fill the cannula. Use this only if it did not."
                    ))
                }
            }
            .environment(\.locale, l.locale)
            .navigationTitle(l.t("Подсещане за канюла", "Katheter-Erinnerung", "Cannula reminder"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(l.t("Готово", "Fertig", "Done")) { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
        .task(id: cannula.on) {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            denied = cannula.on && settings.authorizationStatus == .denied
        }
    }
}

// MARK: - Algorithm

struct RptAlgorithmTab: View {
    @ObservedObject var prefs: RptPrefs
    let days: [RptDay]
    let single: Bool

    private var l: RptLang { prefs.lang }
    private var t: RptThemeKind { prefs.theme }

    private func g(_ v: Double) -> String { RptFmt.glucose(v, mmol: prefs.mmol, l) }

    var body: some View {
        if single, let d = days.first {
            dayView(d)
        } else {
            overrides
            targets
            changes
        }
        legend
    }

    // One day

    @ViewBuilder private func dayView(_ d: RptDay) -> some View {
        if d.algo.isEmpty {
            RptMessage(text: RptText.noData(l), t: t)
        } else {
            line(d, "ISF", t.ink.curve, { $0.isf }, { g($0) + " " + RptFmt.unit(prefs.mmol) })
            line(d, "Ratio", t.ink.smb, { $0.ratio }, { RptFmt.num($0, 2, l) })
            line(d, l.t("Цел", "Ziel", "Target"), t.ink.bolus, { $0.target }, { g($0) + " " + RptFmt.unit(prefs.mmol) })
            changeList(d)
            if prefs.shows(.cycles) { cycles(d) }
        }
    }

    private func line(
        _ d: RptDay, _ title: String, _ color: UIColor, _ value: @escaping (RptAlgo) -> Double, _ text: (Double) -> String
    ) -> some View {
        let r = RptAverage([d]).algoRange(value) ?? (0, 0, 0)
        let ink = t.ink
        let pad = max((r.2 - r.0) * 0.15, r.2 * 0.04, 0.01)
        let lo = r.0 - pad
        let hi = r.2 + pad
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.system(size: 16.5, weight: .semibold)).foregroundColor(t.label)
                Spacer()
                Text(text(r.0) + " - " + text(r.2)).font(.system(size: 13.5)).foregroundColor(t.secondary)
            }
            RptCanvas { pen, size in
                let w = Double(size.width) - 12
                pen.grid(6, 0, w, 54, ink, step: 6)
                var points: [CGPoint] = []
                var before = -1.0
                for e in d.algo where value(e) > 0 {
                    let f = d.fraction(e.date)
                    if f - before > 0.03 {
                        pen.path(points, stroke: color, width: 2.2)
                        points = []
                    }
                    let y = 54 - (value(e) - lo) / (hi - lo) * 54
                    if let last = points.last { points.append(CGPoint(x: 6 + f * w, y: Double(last.y))) }
                    points.append(CGPoint(x: 6 + f * w, y: y))
                    before = f
                }
                pen.path(points, stroke: color, width: 2.2)
                pen.hours(6, 68, w, ink, step: 6, size: 10)
            }
            .frame(height: 70)
        }
        .padding(16)
        .rptCard(t)
    }

    private func changeList(_ d: RptDay) -> some View {
        let list = Array(d.isfChanges.reversed().enumerated())
        return LazyVStack(spacing: 0) {
            HStack {
                Text("\(list.count) " + l.t("смени на ISF", "ISF-Änderungen", "ISF changes")).font(.system(size: 16, weight: .semibold))
                    .foregroundColor(t.label)
                Spacer()
                Text("\(d.algo.count) " + l.t("цикъла", "Zyklen", "loops")).font(.system(size: 13.5)).foregroundColor(t.secondary)
            }
            .padding(16)
            ForEach(list, id: \.offset) { _, c in
                HStack {
                    Text(RptFmt.time(c.date)).foregroundColor(t.secondary).monospacedDigit().frame(width: 56, alignment: .leading)
                    Text("ISF " + g(c.fromIsf) + " → " + g(c.toIsf)).fontWeight(.medium).foregroundColor(t.label)
                    Spacer()
                    Text("Ratio " + RptFmt.num(c.toRatio, 2, l)).font(.system(size: 13.5)).foregroundColor(t.secondary)
                }
                .font(.system(size: 15))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                Rectangle().fill(t.line).frame(height: 0.5).padding(.leading, 16)
            }
        }
        .rptCard(t)
    }

    private func cycleText(_ e: RptAlgo) -> (String, String) {
        let a = "ISF \(g(e.isf)) · CR \(RptFmt.num(e.cr, 1, l)) · Ratio \(RptFmt.num(e.ratio, 2, l))"
        let target = l.t("цел", "Ziel", "target")
        let b = "\(target) \(g(e.target)) · IOB \(RptFmt.num(e.iob, 2, l)) · COB \(RptFmt.num(e.cob, 0, l))"
        let c = "TBR \(RptFmt.num(e.rate, 2, l)) · SMB \(RptFmt.num(e.smb, 2, l))"
        return (a, b + "\n" + c)
    }

    @ViewBuilder private func cycles(_ d: RptDay) -> some View {
        RptCaption(text: l.t("Всички цикли", "Alle Zyklen", "All loop cycles"), t: t)
        LazyVStack(spacing: 0) {
            ForEach(Array(d.algo.reversed().enumerated()), id: \.offset) { _, e in
                RptEventRow(
                    color: Color(t.ink.curve), title: cycleText(e).0, detail: cycleText(e).1, time: RptFmt.time(e.date), t: t
                )
            }
        }
        .rptCard(t)
    }

    // Several days

    private struct Item: Identifiable {
        let id: String
        let start: Date
        let title: String
        let detail: String
    }

    private var overrideItems: [Item] {
        var out: [String: Item] = [:]
        for d in days {
            for o in d.overrides {
                let key = "\(o.start.timeIntervalSince1970)"
                let target = o.target.map { l.t("цел", "Ziel", "target") + " " + g($0) + " " + RptFmt.unit(prefs.mmol) }
                    ?? l.t("целта без промяна", "Ziel unverändert", "target unchanged")
                let name = o.name.isEmpty ? "Override" : o.name
                out[key] = Item(
                    id: key, start: o.start, title: "\(name) · \(RptFmt.num(o.percent, 0, l))% " + l.t("инсулин", "Insulin", "insulin"),
                    detail: RptFmt.duration(o.end.timeIntervalSince(o.start), l) + " · " + target
                )
            }
        }
        return out.values.sorted { $0.start > $1.start }
    }

    private var targetItems: [Item] {
        var out: [String: Item] = [:]
        for d in days {
            for v in d.targets {
                let key = "\(v.start.timeIntervalSince1970)"
                out[key] = Item(
                    id: key, start: v.start, title: g(v.target) + " " + RptFmt.unit(prefs.mmol),
                    detail: RptFmt.duration(v.end.timeIntervalSince(v.start), l)
                )
            }
        }
        return out.values.sorted { $0.start > $1.start }
    }

    @ViewBuilder private func card(_ title: String, _ items: [Item], _ color: UIColor) -> some View {
        RptCaption(text: title, t: t)
        if items.isEmpty {
            RptMessage(text: l.t("Няма записани.", "Keine Einträge.", "None recorded."), t: t)
        } else {
            VStack(spacing: 0) {
                ForEach(items) { i in
                    RptEventRow(
                        color: Color(color), title: i.title, detail: i.detail,
                        time: RptFmt.short(i.start, l) + ", " + RptFmt.time(i.start), t: t
                    )
                }
            }
            .rptCard(t)
        }
    }

    private var overrides: some View { card("Override", overrideItems, t.ink.smb) }

    private var targets: some View {
        card(l.t("Временни цели", "Temporäre Ziele", "Temp targets"), targetItems, t.ink.bolus)
    }

    private func rangeText(_ a: RptAverage, _ perDay: Double) -> String {
        guard let r = a.algoRange({ $0.isf }) else { return "-" }
        return RptFmt.num(perDay, 0, l) + " · ISF " + g(r.0) + " - " + g(r.2)
    }

    @ViewBuilder private var changes: some View {
        if days.count > 14 {
            RptCaption(text: l.t("Смени на ISF на ден, по седмици", "ISF-Änderungen pro Tag, nach Wochen", "ISF changes per day, by week"), t: t)
            RptRows(rows: RptWeek.split(days).map { w in
                let list = w.average.days.filter { !$0.algo.isEmpty }
                let sum = Double(list.reduce(0) { $0 + $1.isfChanges.count }) / Double(max(1, list.count))
                return (RptFmt.range(w.first, w.last, l, short: true), rangeText(w.average, sum))
            }, t: t)
        } else {
            RptCaption(text: l.t("Смени на ISF по дни", "ISF-Änderungen nach Tagen", "ISF changes by day"), t: t)
            RptRows(rows: days.reversed().map { d in
                (RptFmt.short(d.date, l), rangeText(RptAverage([d]), Double(d.isfChanges.count)))
            }, t: t)
        }
    }

    private var legend: some View {
        let wanted = ["ISF", "Ratio", "SMB", "TBR", "CR", l.t("Цел", "Ziel", "Target")]
        let lines = RptText.glossary(l, mmol: prefs.mmol, factor: 0.5).filter { wanted.contains($0.0) }
        return VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, i in
                HStack(alignment: .top, spacing: 8) {
                    Text(i.0).font(.system(size: 14, weight: .semibold)).foregroundColor(t.label).frame(width: 56, alignment: .leading)
                    Text(i.1).font(.system(size: 13)).foregroundColor(t.secondary)
                }
            }
        }
        .padding(16)
        .rptCard(t)
    }
}

// MARK: - Profile

struct RptProfileTab: View {
    @ObservedObject var prefs: RptPrefs
    let resolver: Resolver
    @State var file: RptFile?

    private var l: RptLang { prefs.lang }
    private var t: RptThemeKind { prefs.theme }

    var body: some View {
        let sections = RptSettingsCollector.collect(resolver: resolver, lang: l, mmol: prefs.mmol)
        if prefs.u200, !RptContext.iapsConverts {
            RptMessage(text: RptText.iapsUnitsLine(l), t: t)
        }
        // Only the profile itself is shown open, long lists are one tap away.
        ForEach(Array(sections.enumerated()), id: \.offset) { i, s in
            if i < 4 {
                RptCaption(text: s.title, t: t)
                RptRows(rows: s.lines, t: t)
            }
        }
        VStack(spacing: 0) {
            ForEach(Array(sections.enumerated()), id: \.offset) { i, s in
                if i >= 4 {
                    NavigationLink {
                        ScrollView { RptRows(rows: s.lines, t: t).padding(16) }
                            .navigationTitle(s.title)
                            .navigationBarTitleDisplayMode(.inline)
                            .rptScreen(t)
                    } label: { row(s.title, t.label) }
                        .buttonStyle(.plain)
                }
            }
            Button {
                var options = RptPdfOptions()
                options.lang = l
                options.mmol = prefs.mmol
                options.economy = prefs.economy
                options.patient = prefs.patient
                if prefs.u200, !RptContext.iapsConverts {
                    options.insulinLine = RptText.iapsUnitsLine(l)
                    options.insulinShort = RptText.iapsUnits(l)
                }
                file = RptSettingsPDF.write(sections, options: options).map { RptFile(url: $0) }
            } label: { row(l.t("Експорт на настройките (PDF)", "Einstellungen exportieren (PDF)", "Export settings (PDF)"), t.accent) }
                .buttonStyle(.plain)
        }
        .rptCard(t)
        .padding(.top, 8)
        .sheet(item: $file) { f in
            NavigationView { RptPreview(url: f.url, title: l.t("Настройки", "Einstellungen", "Settings")) }
                .navigationViewStyle(.stack)
        }
    }

    private func row(_ title: String, _ color: Color) -> some View {
        HStack {
            Text(title).foregroundColor(color)
            Spacer()
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundColor(t.secondary)
        }
        .font(.system(size: 15.5))
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .contentShape(Rectangle())
    }
}

struct RptFile: Identifiable {
    let url: URL
    var id: String { url.path }
}

// MARK: - What is shown on the screen

struct RptFilterSheet: View {
    @ObservedObject var prefs: RptPrefs
    @Environment(\.dismiss) var dismiss

    private var l: RptLang { prefs.lang }

    private func binding(_ s: RptShow) -> Binding<Bool> {
        Binding(
            get: { prefs.shows(s) },
            set: { on in
                if on { _ = prefs.hidden.remove(s) } else { _ = prefs.hidden.insert(s) }
            }
        )
    }

    var body: some View {
        NavigationView {
            Form {
                Section {
                    ForEach(RptShow.allCases) { s in Toggle(s.title(l), isOn: binding(s)) }
                } footer: {
                    Text(l.t(
                        "Важи за екрана. За PDF избираш отделно.", "Gilt für den Bildschirm. Für das PDF wählst du getrennt.",
                        "For the screen. The PDF has its own choice."
                    ))
                }
                Section(header: Text(l.t("Цели", "Ziele", "Goals"))) {
                    Stepper(value: $prefs.goals.minInRange, in: 30 ... 100, step: 5) {
                        Text(l.t("В диапазон, поне", "Im Bereich, mindestens", "In range, at least") + " \(Int(prefs.goals.minInRange))%")
                    }
                    Stepper(value: $prefs.goals.maxLow, in: 1 ... 20, step: 1) {
                        Text(l.t("Ниска, най-много", "Niedrig, höchstens", "Low, at most") + " \(Int(prefs.goals.maxLow))%")
                    }
                }
                Section(header: Text(l.t("Тема на екрана", "Bildschirmdesign", "Screen theme"))) {
                    Picker("", selection: $prefs.theme) {
                        ForEach(RptThemeKind.allCases) { Text($0.title(l)).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                RptPatientSection(prefs: prefs)
                RptInsulinSection(prefs: prefs)
                Section(header: Text(l.t("Език и единици", "Sprache und Einheit", "Language and unit"))) {
                    RptLanguagePicker(prefs: prefs)
                    RptUnitPicker(prefs: prefs)
                }
            }
            .navigationTitle(l.t("Какво да се показва", "Was angezeigt wird", "What to show"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(l.t("Готово", "Fertig", "Done")) { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

/// Real units for U200 in the pump.
struct RptInsulinSection: View {
    @ObservedObject var prefs: RptPrefs

    private var l: RptLang { prefs.lang }

    var body: some View {
        Section {
            Toggle(l.t("Инсулин U200", "Insulin U200", "Insulin U200"), isOn: $prefs.u200)
        } footer: {
            if RptContext.iapsConverts {
                Text(l.t(
                    "iAPS вече сам пресмята концентрацията, затова ключът не променя нищо.",
                    "iAPS rechnet die Konzentration bereits selbst um, der Schalter ändert nichts.",
                    "iAPS already converts the concentration itself, so this switch changes nothing."
                ))
            } else {
                Text(l.t(
                    "Отчетът показва истинските единици: дозите по 2, ISF и CR делено на 2. Само за показване, iAPS и помпата не се променят.",
                    "Der Bericht zeigt echte Einheiten: Dosen mal 2, ISF und CR geteilt durch 2. Nur Anzeige, iAPS und Pumpe bleiben gleich.",
                    "The report shows real units: doses times 2, ISF and CR divided by 2. Display only, iAPS and the pump stay the same."
                ))
            }
        }
    }
}

/// Name and date of birth for the title of the PDF.
struct RptPatientSection: View {
    @ObservedObject var prefs: RptPrefs

    private var l: RptLang { prefs.lang }

    private var hasBirth: Binding<Bool> {
        Binding(
            get: { prefs.birth != nil },
            set: { on in prefs.birth = on ? (prefs.birth ?? Self.start) : nil }
        )
    }

    private var date: Binding<Date> {
        Binding(get: { prefs.birth ?? Self.start }, set: { prefs.birth = $0 })
    }

    private static let start = Calendar.current.date(from: DateComponents(year: 1980, month: 1, day: 1)) ?? Date()

    var body: some View {
        Section {
            TextField(l.t("Име и фамилия", "Vor- und Nachname", "Name"), text: $prefs.name)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
            Toggle(l.t("Рождена дата", "Geburtsdatum", "Date of birth"), isOn: hasBirth)
            if prefs.birth != nil {
                DatePicker("", selection: date, in: ...Date(), displayedComponents: .date)
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .environment(\.locale, l.locale)
            }
        } header: {
            Text(l.t("Пациент", "Patient", "Patient"))
        } footer: {
            Text(l.t(
                "Излиза в PDF. Празно име не се печата.", "Steht im PDF. Ein leerer Name wird nicht gedruckt.",
                "Printed in the PDF. An empty name is left out."
            ))
        }
    }
}

struct RptLanguagePicker: View {
    @ObservedObject var prefs: RptPrefs

    var body: some View {
        Picker("", selection: $prefs.lang) {
            ForEach(RptLang.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
    }
}

struct RptUnitPicker: View {
    @ObservedObject var prefs: RptPrefs

    var body: some View {
        Picker("", selection: $prefs.mmol) {
            Text("mmol/L").tag(true)
            Text("mg/dL").tag(false)
        }
        .pickerStyle(.segmented)
    }
}

// MARK: - PDF for the doctor

struct RptExportSheet: View {
    @ObservedObject var prefs: RptPrefs
    @ObservedObject var model: RptModel
    @State var range: RptRange
    @State var weekPages = false
    @State var dayPages = false
    @State var working = false
    @State var file: URL?
    @Environment(\.dismiss) var dismiss

    private var l: RptLang { prefs.lang }

    private var days: [RptDay] { model.list(range.first, range.last) }

    /// The same factor the loaded days were calculated with.
    private var factor: Double { model.context.insulinFactor }

    private var options: RptPdfOptions {
        var o = RptPdfOptions()
        o.lang = prefs.lang
        o.mmol = prefs.mmol
        o.economy = prefs.economy
        o.patient = prefs.patient
        if factor != 1 {
            o.insulinLine = RptText.realUnitsLine(prefs.lang)
            o.insulinShort = RptText.realUnits(prefs.lang)
        }
        o.goals = prefs.goals
        o.hidden = prefs.pdfHidden
        o.weekPages = weekPages
        o.dayPages = dayPages
        o.person = model.context.person
        o.fpuFactor = model.context.fpuFactor
        o.scheduled = model.context.basal.map { (minute: $0.minute, rate: $0.rate * factor) }
        return o
    }

    private var report: RptReport {
        RptReport(
            days: days, options: options,
            profile: RptSettingsCollector.collect(resolver: model.resolver, lang: prefs.lang, mmol: prefs.mmol, factor: factor)
        )
    }

    /// 1, 7, 30, 90 days or the period that was chosen on the screen
    private var presets: Binding<Int> {
        Binding(
            get: {
                if range.period == .week { return 7 }
                if range.period == .custom, range.length > 0 { return range.length }
                return 0
            },
            set: { n in
                if n == 7 { range.period = .week } else {
                    if n == 0 { range.ownFirst = range.first }
                    range.anchor = range.last
                    range.length = n
                    range.period = .custom
                }
            }
        )
    }

    private func binding(_ p: RptPdfPart) -> Binding<Bool> {
        Binding(
            get: { !prefs.pdfHidden.contains(p) },
            set: { on in
                if on { _ = prefs.pdfHidden.remove(p) } else { _ = prefs.pdfHidden.insert(p) }
            }
        )
    }

    private func plus(_ n: Int) -> String { "+\(n) " + l.t("страници", "Seiten", "pages") }

    private var isLong: Bool { days.count > 14 }

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text(range.title(l))) {
                    Picker("", selection: presets) {
                        Text("7 " + l.t("дни", "Tage", "days")).tag(7)
                        Text("14").tag(14)
                        Text("30").tag(30)
                        Text("90").tag(90)
                        Text(l.t("Дати", "Daten", "Dates")).tag(0)
                    }
                    .pickerStyle(.segmented)
                    if range.period == .custom, range.length == 0 {
                        DatePicker(l.t("От", "Von", "From"), selection: day($range.ownFirst), in: ...range.anchor, displayedComponents: .date)
                        DatePicker(l.t("До", "Bis", "To"), selection: day($range.anchor), in: ...Date(), displayedComponents: .date)
                    }
                }
                Section {
                    RptLanguagePicker(prefs: prefs)
                    RptUnitPicker(prefs: prefs)
                    Picker("", selection: $prefs.economy) {
                        Text(l.t("Цветен печат", "Farbdruck", "Color print")).tag(false)
                        Text(l.t("Икономичен", "Sparsam", "Economical")).tag(true)
                    }
                    .pickerStyle(.segmented)
                }
                RptPatientSection(prefs: prefs)
                RptInsulinSection(prefs: prefs)
                if isLong { details }
                Section(header: Text(l.t("Какво да влезе в PDF", "Was ins PDF kommt", "What goes into the PDF"))) {
                    ForEach(RptPdfPart.allCases) { p in
                        if !isLong || (p != .list && p != .eachDay && p != .notes) {
                            Toggle(p.title(l), isOn: binding(p))
                        }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) { createButton }
            .navigationTitle(l.t("PDF за лекаря", "PDF für den Arzt", "PDF for the doctor"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(l.t("Затвори", "Schließen", "Close")) { dismiss() }
                }
            }
            .background(
                NavigationLink(isActive: Binding(get: { file != nil }, set: { if !$0 { file = nil } })) {
                    if let url = file { RptPreview(url: url, title: l.t("PDF за лекаря", "PDF für den Arzt", "PDF for the doctor")) }
                } label: { EmptyView() }
                    .hidden()
            )
            .environment(\.locale, l.locale)
        }
        .navigationViewStyle(.stack)
        .task(id: range.first) { await model.ensure(from: range.first) }
    }

    private var details: some View {
        Section(header: Text(l.t("Подробности", "Ausführlichkeit", "Details"))) {
            Toggle(l.t("Средно по седмици", "Mittel nach Wochen", "Weekly averages"), isOn: binding(.list))
            Toggle(isOn: $weekPages) {
                two(l.t("Всяка седмица поотделно", "Jede Woche einzeln", "Every week on its own page"), plus((days.count + 6) / 7))
            }
            Toggle(isOn: $dayPages) {
                two(l.t("Всеки ден поотделно", "Jeder Tag einzeln", "Every day on its own page"), plus(days.filter { $0.hasData }.count))
            }
        }
    }

    private func two(_ a: String, _ b: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(a)
            Text(b).font(.caption).foregroundColor(.secondary)
        }
    }

    private func day(_ b: Binding<Date>) -> Binding<Date> {
        Binding(get: { b.wrappedValue }, set: { b.wrappedValue = Calendar.current.startOfDay(for: $0) })
    }

    private var createButton: some View {
        let count = report.pages().count
        let busy = working || model.loading
        let name = l.t("Създай PDF", "PDF erstellen", "Create PDF")
        let unit = count == 1 ? l.t("страница", "Seite", "page") : l.t("страници", "Seiten", "pages")
        return Button { create() } label: {
            HStack(spacing: 8) {
                if busy { ProgressView().tint(.white) }
                Text("\(name) · \(count) \(unit)")
                .font(.system(size: 17, weight: .semibold))
            }
            .foregroundColor(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(Capsule().fill(Color.accentColor))
        }
        .disabled(busy || count == 0)
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }

    private func create() {
        working = true
        let job = report
        Task {
            let url = await Task.detached(priority: .userInitiated) { job.write() }.value
            working = false
            file = url
        }
    }
}

struct RptPreview: View {
    let url: URL
    let title: String

    var body: some View {
        RptPdfView(url: url)
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
                }
            }
    }
}

struct RptPdfView: UIViewRepresentable {
    let url: URL

    func makeUIView(context _: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.document = PDFDocument(url: url)
        return view
    }

    func updateUIView(_ view: PDFView, context _: Context) {
        if view.document?.documentURL != url { view.document = PDFDocument(url: url) }
    }
}

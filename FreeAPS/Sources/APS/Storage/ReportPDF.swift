import SwiftUI
import UIKit

// Report module, drawing part. The same drawing code is used for the charts on the screen and for the
// PDF, so both always show the same picture. Pages are drawn as vectors and as real text.

// MARK: - Colors

struct RptInk {
    var label: UIColor
    var secondary: UIColor
    var line: UIColor
    /// very low, low, in range, high, very high
    var zones: [UIColor]
    var curve: UIColor
    var basal: UIColor
    var basalFill: UIColor
    var bolus: UIColor
    var smb: UIColor
    var meal: UIColor
    var mealText: UIColor
    var fpu: UIColor
    var band: UIColor
    var error: UIColor
    /// red, yellow, green
    var scores: [UIColor]
    var scoreText: [UIColor]
    var carbsText: UIColor
    var fpuText: UIColor
    /// orange, mint, green, cyan, yellow
    var levels: [UIColor]

    private static func rgb(_ r: Int, _ g: Int, _ b: Int, _ a: Double = 1) -> UIColor {
        UIColor(red: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: CGFloat(a))
    }

    static let paper = RptInk(
        label: rgb(27, 32, 54), secondary: rgb(110, 110, 120), line: rgb(228, 229, 236),
        zones: [rgb(215, 0, 21), rgb(255, 107, 44), rgb(52, 199, 89), rgb(255, 196, 0), rgb(240, 138, 0)],
        curve: rgb(30, 159, 184), basal: rgb(30, 159, 184), basalFill: rgb(191, 228, 235),
        bolus: rgb(0, 122, 255), smb: rgb(175, 82, 222),
        meal: rgb(255, 196, 0), mealText: rgb(40, 30, 0), fpu: rgb(255, 156, 0),
        band: rgb(52, 199, 89, 0.14), error: rgb(215, 0, 21),
        scores: [rgb(255, 59, 48), rgb(255, 204, 0), rgb(52, 199, 89)],
        scoreText: [rgb(215, 0, 21), rgb(168, 119, 0), rgb(30, 142, 62)],
        carbsText: rgb(185, 137, 0), fpuText: rgb(179, 107, 0),
        levels: [rgb(255, 143, 31), rgb(20, 194, 174), rgb(52, 199, 89), rgb(31, 181, 224), rgb(255, 196, 0)]
    )

    private static func gray(_ v: Double, _ a: Double = 1) -> UIColor { UIColor(white: CGFloat(v), alpha: CGFloat(a)) }

    /// Saves ink: only gray, almost no filled areas.
    static let economy = RptInk(
        label: gray(0), secondary: gray(0.35), line: gray(0.85),
        zones: [gray(0), gray(0.3), gray(0.82), gray(0.6), gray(0.45)],
        curve: gray(0.15), basal: gray(0.35), basalFill: gray(0.94),
        bolus: gray(0.1), smb: gray(0.5),
        meal: gray(0.9), mealText: gray(0), fpu: gray(0.75),
        band: gray(0.5, 0.08), error: gray(0),
        scores: [gray(0.55), gray(0.78), gray(0.93)],
        scoreText: [gray(0), gray(0), gray(0)],
        carbsText: gray(0), fpuText: gray(0),
        levels: [gray(0.35), gray(0.5), gray(0.6), gray(0.5), gray(0.25)]
    )

    static let light: RptInk = {
        var i = paper
        i.label = .black
        i.secondary = rgb(142, 142, 147)
        i.line = rgb(229, 229, 234)
        i.zones = [rgb(255, 59, 48), rgb(255, 107, 44), rgb(52, 199, 89), rgb(255, 204, 0), rgb(240, 138, 0)]
        i.curve = rgb(48, 176, 199)
        i.error = rgb(255, 59, 48)
        i.meal = rgb(255, 204, 0)
        i.scoreText = [rgb(255, 59, 48), rgb(200, 145, 0), rgb(52, 199, 89)]
        return i
    }()

    static let dark: RptInk = {
        var i = light
        i.label = .white
        i.secondary = rgb(152, 152, 159)
        i.line = rgb(56, 56, 58)
        i.zones = [rgb(255, 69, 58), rgb(255, 120, 60), rgb(48, 209, 88), rgb(255, 214, 10), rgb(250, 150, 10)]
        i.curve = rgb(64, 200, 224)
        i.basal = rgb(64, 200, 224)
        i.basalFill = rgb(64, 200, 224, 0.3)
        i.bolus = rgb(10, 132, 255)
        i.smb = rgb(191, 90, 242)
        i.fpu = rgb(255, 193, 69)
        i.band = rgb(48, 209, 88, 0.16)
        i.scores = [rgb(255, 69, 58), rgb(255, 214, 10), rgb(48, 209, 88)]
        i.scoreText = i.scores
        return i
    }()

    static let color: RptInk = {
        var i = dark
        i.secondary = rgb(204, 192, 245)
        i.line = rgb(96, 76, 170)
        i.zones = [rgb(255, 105, 97), rgb(255, 140, 80), rgb(110, 231, 140), rgb(255, 214, 10), rgb(255, 159, 10)]
        i.curve = rgb(100, 220, 230)
        i.basal = i.curve
        i.basalFill = rgb(100, 220, 230, 0.3)
        i.bolus = rgb(90, 170, 255)
        i.smb = rgb(220, 160, 255)
        i.band = rgb(110, 231, 140, 0.18)
        i.scores = [rgb(255, 105, 97), rgb(255, 214, 10), rgb(110, 231, 140)]
        i.scoreText = i.scores
        return i
    }()
}

// MARK: - Pen

enum RptAlign {
    case left
    case center
    case right
}

/// Thin helper around Core Graphics. `y` of a text is its base line.
final class RptPen {
    let c: CGContext

    init(_ context: CGContext) { c = context }

    func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ color: UIColor, r: Double = 0) {
        guard w > 0, h > 0 else { return }
        c.setFillColor(color.cgColor)
        let box = CGRect(x: x, y: y, width: w, height: h)
        if r > 0 {
            let radius = CGFloat(min(r, min(w, h) / 2))
            c.addPath(CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil))
            c.fillPath()
        } else {
            c.fill(box)
        }
    }

    func circle(_ x: Double, _ y: Double, _ r: Double, _ color: UIColor, stroke: UIColor? = nil) {
        let box = CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)
        c.setFillColor(color.cgColor)
        c.fillEllipse(in: box)
        if let s = stroke {
            c.setStrokeColor(s.cgColor)
            c.setLineWidth(0.3)
            c.strokeEllipse(in: box)
        }
    }

    func line(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, _ color: UIColor, _ w: Double = 0.6, dash: Bool = false) {
        c.saveGState()
        c.setStrokeColor(color.cgColor)
        c.setLineWidth(CGFloat(w))
        c.setLineCap(.round)
        if dash { c.setLineDash(phase: 0, lengths: [2, 2]) }
        c.move(to: CGPoint(x: x1, y: y1))
        c.addLine(to: CGPoint(x: x2, y: y2))
        c.strokePath()
        c.restoreGState()
    }

    func path(_ p: [CGPoint], stroke: UIColor?, width: Double = 1.5, fill: UIColor? = nil) {
        guard p.count > 1 else { return }
        if let f = fill {
            c.setFillColor(f.cgColor)
            c.addLines(between: p)
            c.closePath()
            c.fillPath()
        }
        if let s = stroke {
            c.setStrokeColor(s.cgColor)
            c.setLineWidth(CGFloat(width))
            c.setLineCap(.round)
            c.setLineJoin(.round)
            c.addLines(between: p)
            c.strokePath()
        }
    }

    func triangle(_ x: Double, _ y: Double, _ size: Double, _ color: UIColor) {
        path(
            [CGPoint(x: x, y: y), CGPoint(x: x + size * 0.55, y: y + size), CGPoint(x: x - size * 0.55, y: y + size)],
            stroke: nil, fill: color
        )
    }

    @discardableResult func text(
        _ s: String, _ x: Double, _ y: Double, _ size: Double = 9,
        _ weight: UIFont.Weight = .regular, _ color: UIColor, _ align: RptAlign = .left, max: Double? = nil
    ) -> Double {
        guard !s.isEmpty else { return 0 }
        let font = UIFont.monospacedDigitSystemFont(ofSize: CGFloat(size), weight: weight)
        var shown = s
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        var width = Double((shown as NSString).size(withAttributes: attributes).width)
        if let limit = max, width > limit {
            while shown.count > 1, width > limit {
                shown = String(shown.dropLast(shown.last == "…" ? 2 : 1)) + "…"
                width = Double((shown as NSString).size(withAttributes: attributes).width)
            }
        }
        let left = align == .left ? x : align == .right ? x - width : x - width / 2
        (shown as NSString).draw(at: CGPoint(x: left, y: y - Double(font.ascender)), withAttributes: attributes)
        return width
    }

    /// Text over several lines. Returns the height.
    @discardableResult func paragraph(
        _ s: String, _ x: Double, _ y: Double, _ w: Double, _ size: Double, _ color: UIColor
    ) -> Double {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: CGFloat(size)), .foregroundColor: color
        ]
        let limit = CGSize(width: w, height: 400)
        let box = (s as NSString).boundingRect(
            with: limit, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes, context: nil
        )
        (s as NSString).draw(
            with: CGRect(x: x, y: y, width: w, height: Double(box.height) + 2),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes, context: nil
        )
        return Double(box.height)
    }

    // MARK: Shared pictures

    func ring(_ x: Double, _ y: Double, _ r: Double, _ w: Double, _ zones: [Double], _ ink: RptInk) {
        var angle = -Double.pi / 2
        c.setLineWidth(CGFloat(w))
        c.setLineCap(.butt)
        let sum = zones.reduce(0, +)
        guard sum > 0 else {
            c.setStrokeColor(ink.line.cgColor)
            c.strokeEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
            return
        }
        for (i, v) in zones.enumerated() where v > 0 {
            let sweep = v / sum * 2 * Double.pi
            let gap = v / sum > 0.02 ? 0.012 : 0
            c.setStrokeColor(ink.zones[i].cgColor)
            c.addArc(
                center: CGPoint(x: x, y: y), radius: CGFloat(r),
                startAngle: CGFloat(angle + gap), endAngle: CGFloat(angle + sweep - gap), clockwise: false
            )
            c.strokePath()
            angle += sweep
        }
    }

    func face(_ x: Double, _ y: Double, _ r: Double, _ score: Int, _ ink: RptInk) {
        let dark = UIColor(white: 0.13, alpha: 1)
        circle(x, y, r, ink.scores[score])
        circle(x - r * 0.34, y - r * 0.2, r * 0.11, dark)
        circle(x + r * 0.34, y - r * 0.2, r * 0.11, dark)
        c.setStrokeColor(dark.cgColor)
        c.setLineWidth(CGFloat(r * 0.13))
        c.setLineCap(.round)
        switch score {
        case 2:
            c.move(to: CGPoint(x: x - r * 0.45, y: y + r * 0.2))
            c.addQuadCurve(to: CGPoint(x: x + r * 0.45, y: y + r * 0.2), control: CGPoint(x: x, y: y + r * 0.75))
        case 1:
            c.move(to: CGPoint(x: x - r * 0.4, y: y + r * 0.35))
            c.addLine(to: CGPoint(x: x + r * 0.4, y: y + r * 0.35))
        default:
            c.move(to: CGPoint(x: x - r * 0.42, y: y + r * 0.5))
            c.addQuadCurve(to: CGPoint(x: x + r * 0.42, y: y + r * 0.5), control: CGPoint(x: x, y: y + r * 0.02))
        }
        c.strokePath()
    }

    /// Glucose curve in the box. Points are (0 to 1, mg/dL). Returns the function from mg/dL to y.
    @discardableResult func glucose(
        _ x: Double, _ y: Double, _ w: Double, _ h: Double, _ points: [(Double, Double)], _ ink: RptInk,
        width: Double = 1.7, top: Double = 290, gap: Double = 0.016
    ) -> (Double) -> Double {
        let bottom = 36.0
        let toY: (Double) -> Double = { v in y + h - (min(top, max(bottom, v)) - bottom) / (top - bottom) * h }
        rect(x, toY(180), w, toY(70) - toY(180), ink.band, r: 2)
        curve(points, x, w, toY, ink, width: width, gap: gap)
        return toY
    }

    /// Line that is red below and orange above the range.
    private func curve(
        _ points: [(Double, Double)], _ x: Double, _ w: Double, _ toY: (Double) -> Double, _ ink: RptInk,
        width: Double, gap: Double
    ) {
        func colorOf(_ v: Double) -> UIColor { v < 70 ? ink.zones[0] : v > 180 ? ink.zones[4] : ink.curve }
        var part: [CGPoint] = []
        var color = ink.curve
        for (i, p) in points.enumerated() {
            let point = CGPoint(x: x + p.0 * w, y: toY(p.1))
            let own = colorOf(p.1)
            if i == 0 {
                part = [point]
                color = own
                continue
            }
            if p.0 - points[i - 1].0 > gap {
                path(part, stroke: color, width: width)
                part = [point]
                color = own
                continue
            }
            part.append(point)
            if own != color {
                path(part, stroke: color, width: width)
                part = [point]
                color = own
            }
        }
        path(part, stroke: color, width: width)
    }

    func dots(_ day: RptDay, _ x: Double, _ w: Double, _ toY: (Double) -> Double, _ ink: RptInk, scale k: Double = 1) {
        for d in day.dots {
            guard let v = day.glucoseNear(d.date) else { continue }
            circle(
                x + day.fraction(d.date) * w, toY(v) + 13 * k, (4 + d.grams * 0.5) / 2 * k, ink.fpu,
                stroke: ink.label
            )
        }
    }

    /// Overrides as a band and temporary targets as a line.
    func plans(_ day: RptDay, _ x: Double, _ y: Double, _ w: Double, _ toY: (Double) -> Double, _ ink: RptInk, _ l: RptLang) {
        for o in day.overrides {
            let a = x + day.fraction(o.start) * w
            let b = x + day.fraction(o.end) * w
            rect(a, y, max(2, b - a), 4, ink.smb, r: 2)
            let half = Double((o.title(l) as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 9)]).width) / 2 + 2
            text(o.title(l), min(x + w - half, max(x + half, (a + b) / 2)), y + 14, 8.5, .semibold, ink.smb, .center)
        }
        for t in day.targets {
            line(x + day.fraction(t.start) * w, toY(t.target), x + day.fraction(t.end) * w, toY(t.target), ink.bolus, 2.2)
        }
    }

    func hours(_ x: Double, _ y: Double, _ w: Double, _ ink: RptInk, step: Int = 3, size: Double = 7) {
        for h in stride(from: 0, through: 24, by: step) {
            text(String(format: "%02d", h), x + w * Double(h) / 24, y, size, .regular, ink.secondary, .center)
        }
    }

    func grid(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ ink: RptInk, step: Int = 3) {
        for hour in stride(from: 0, through: 24, by: step) {
            let at = x + w * Double(hour) / 24
            line(at, y, at, y + h, ink.line, 0.5)
        }
    }

    /// Typical day: middle line with the ranges of 50 % and 90 % of the time.
    func typical(
        _ a: RptAverage, _ x: Double, _ y: Double, _ w: Double, _ h: Double, _ ink: RptInk,
        outer: Bool = true, width: Double = 2.2
    ) -> (Double) -> Double {
        let q = a.typicalDay([0.05, 0.25, 0.5, 0.75, 0.95])
        let middle: [(Double, Double)] = q[2].enumerated().compactMap { i, v in v.map { ((Double(i) + 0.5) / 48, $0) } }
        let toY = glucose(x, y, w, h, middle, ink, width: width, gap: 0.05)
        func band(_ lo: [Double?], _ hi: [Double?], _ alpha: Double) {
            var up: [CGPoint] = []
            var down: [CGPoint] = []
            for i in 0 ..< 48 {
                guard let a = lo[i], let b = hi[i] else { continue }
                let at = x + (Double(i) + 0.5) / 48 * w
                up.append(CGPoint(x: at, y: toY(b)))
                down.append(CGPoint(x: at, y: toY(a)))
            }
            path(up + down.reversed(), stroke: nil, fill: ink.curve.withAlphaComponent(CGFloat(alpha)))
        }
        if outer { band(q[0], q[4], 0.16) }
        band(q[1], q[3], 0.28)
        curve(middle, x, w, toY, ink, width: width, gap: 0.05)
        return toY
    }
}

extension RptDay {
    var points: [(Double, Double)] { glucose.map { (fraction($0.date), $0.mgdl) } }
}

// MARK: - What goes into the PDF

enum RptPdfPart: String, CaseIterable, Identifiable {
    case summary
    case compare
    case loop
    case boluses
    case trend
    case real
    case list
    case eachDay
    case notes
    case fpu
    case meals
    case micros
    case insulin
    case algorithm
    case overrides
    case pump
    case errors
    case profile
    case glossary

    var id: String { rawValue }

    func title(_ l: RptLang) -> String {
        switch self {
        case .summary: return l.t("Обобщение и цели", "Übersicht und Ziele", "Summary and goals")
        case .compare: return RptCard.compare.title(l)
        case .loop: return RptCard.loop.title(l)
        case .boluses: return l.t("Болуси, канюла и резервоар", "Boli, Katheter und Reservoir", "Boluses, cannula and reservoir")
        case .trend: return RptCard.trend.title(l)
        case .real: return RptCard.real.title(l)
        case .list: return l.t("Седмицата по дни", "Woche nach Tagen", "Week by day")
        case .eachDay: return l.t("Всеки ден поотделно", "Jeder Tag einzeln", "Every day on its own page")
        case .notes: return l.t("Какво съм ял (бележки)", "Was ich gegessen habe (Notizen)", "What I ate (notes)")
        case .fpu: return l.t("FPU, мазнини и белтъчини", "FPE, Fett und Eiweiß", "FPU, fat and protein")
        case .meals: return l.t("Хранения: закуска, обяд, вечеря", "Mahlzeiten: Früh, Mittag, Abend", "Meals: breakfast, lunch, dinner")
        case .micros: return l.t("Витамини и минерали", "Vitamine und Mineralstoffe", "Vitamins and minerals")
        case .insulin: return l.t("Инсулин и базал", "Insulin und Basal", "Insulin and basal")
        case .algorithm: return l.t("Алгоритъм: ISF, Ratio, цел", "Algorithmus: ISF, Ratio, Ziel", "Algorithm: ISF, ratio, target")
        case .overrides: return l.t("Override и временни цели", "Override und temporäre Ziele", "Overrides and temp targets")
        case .pump: return l.t("Помпа: сет, резервоар, батерия", "Pumpe: Katheter, Reservoir, Batterie", "Pump: set, reservoir, battery")
        case .errors: return l.t("Запушване, връзка, грешки", "Verstopfung, Verbindung, Fehler", "Occlusion, connection, errors")
        case .profile: return l.t("Профил и настройки", "Profil und Einstellungen", "Profile and settings")
        case .glossary: return l.t("Речник за лекаря", "Glossar für den Arzt", "Glossary for the doctor")
        }
    }
}

struct RptPdfOptions {
    var lang: RptLang = .bg
    /// Name and date of birth, empty when nothing was entered.
    var patient = ""
    /// Says which units are printed, empty for normal U100 insulin.
    var insulinLine = ""
    var insulinShort = ""
    var mmol = true
    var economy = false
    var goals = RptGoals()
    var hidden: Set<RptPdfPart> = []
    /// Only for periods of more than 14 days.
    var weekPages = false
    var dayPages = false
    var person = RptPerson()
    var fpuFactor = 0.5
    var scheduled: [(minute: Int, rate: Double)] = []

    func has(_ p: RptPdfPart) -> Bool { !hidden.contains(p) }
}

// MARK: - One page

struct RptColumn {
    let width: Double
    var right = true
}

struct RptTile {
    let title: String
    let value: String
    var unit: String = ""
    var color: UIColor?
}

final class RptPage {
    static let width = 523.0
    static let bottom = 806.0

    let pen: RptPen
    let ink: RptInk
    let o: RptPdfOptions
    var y = 44.0

    init(_ pen: RptPen, _ ink: RptInk, _ options: RptPdfOptions) {
        self.pen = pen
        self.ink = ink
        o = options
    }

    var l: RptLang { o.lang }
    var w: Double { RptPage.width }

    func g(_ mg: Double) -> String { RptFmt.glucose(mg, mmol: o.mmol, l) }
    func g(_ mg: Double?) -> String { mg.map { RptFmt.glucose($0, mmol: o.mmol, l) } ?? "-" }
    func n(_ v: Double, _ digits: Int = 0) -> String { RptFmt.num(v, digits, l) }
    func u(_ v: Double?) -> String { v.map { RptFmt.num($0, 1, l) + " U" } ?? "-" }
    func u1(_ v: Double?) -> String { v.map { RptFmt.num($0, 1, l) } ?? "-" }

    func header(_ title: String, _ sub: String) {
        pen.text(title, 0, y + 6, 20, .bold, ink.label, max: 340)
        pen.text(sub, w, y + 6, 9, .regular, ink.secondary, .right)
        pen.rect(0, y + 16, w, 2, o.economy ? ink.label : ink.curve)
        y += 32
    }

    /// Under the title of the first page. All pages repeat it at the bottom.
    func patientLine() {
        if !o.patient.isEmpty {
            pen.text(o.patient, 0, y + 4, 11, .semibold, ink.label, max: w)
            y += 12
        }
        if !o.insulinLine.isEmpty {
            pen.text(o.insulinLine, 0, y + 4, 9, .semibold, ink.error, max: w)
            y += 12
        }
    }

    func heading(_ s: String, x: Double = 0) {
        y += 8
        pen.text(s, x, y + 9, 11.5, .semibold, ink.label, max: w - x)
        y += 17
    }

    func note(_ s: String) {
        y += pen.paragraph(s, 0, y, w, 8.5, ink.secondary) + 5
    }

    func tiles(_ items: [RptTile], x: Double = 0, width: Double = RptPage.width) {
        let step = width / Double(max(1, items.count))
        for (i, t) in items.enumerated() {
            let left = x + Double(i) * step
            let used = pen.text(t.value, left, y + 15, items.count > 7 ? 15 : 17, .bold, t.color ?? ink.label, max: step - 4)
            pen.text(t.unit, left + used + 2, y + 15, 7.5, .regular, ink.secondary, max: max(1, step - used - 5))
            pen.text(t.title, left, y + 26, 8, .regular, ink.secondary, max: step - 5)
        }
        y += 34
    }

    func key(_ items: [(UIColor, String)]) {
        var x = 0.0
        for item in items {
            pen.circle(x + 3.5, y + 6, 3.5, item.0)
            x += pen.text(item.1, x + 11, y + 9, 8.5, .regular, ink.secondary) + 24
        }
        y += 15
    }

    /// Table that never leaves the page. Rows that do not fit are counted in the last line.
    func table(
        _ columns: [RptColumn], _ head: [String], _ rows: [[String]],
        x: Double = 0, rowHeight: Double = 15, boldLast: Bool = false, bottom: Double = RptPage.bottom
    ) {
        let size = min(8.5, rowHeight * 0.6)
        func draw(_ cells: [String], _ color: UIColor, _ weight: UIFont.Weight) {
            var left = x
            for (i, c) in columns.enumerated() {
                if i < cells.count {
                    let at = c.right ? left + c.width : left
                    pen.text(cells[i], at, y + rowHeight * 0.68, size, weight, color, c.right ? .right : .left, max: c.width - 3)
                }
                left += c.width
            }
            y += rowHeight
        }
        let total = columns.reduce(0) { $0 + $1.width }
        if !head.isEmpty {
            draw(head, ink.secondary, .medium)
            pen.line(x, y, x + total, y, ink.secondary, 0.6)
        }
        let room = max(1, Int((bottom - y) / rowHeight))
        var shown = rows
        var rest = 0
        if rows.count > room {
            let keep = max(0, room - 1)
            rest = rows.count - keep
            shown = Array(rows.prefix(keep))
        }
        for (i, r) in shown.enumerated() {
            draw(r, ink.label, boldLast && rest == 0 && i == shown.count - 1 ? .bold : .regular)
            pen.line(x, y, x + total, y, ink.line, 0.5)
        }
        if rest > 0 { draw(["+ \(rest)"], ink.secondary, .regular) }
    }
}

// MARK: - Report

struct RptReport {
    typealias Drawer = (RptPage) -> Void

    let days: [RptDay]
    let options: RptPdfOptions
    let profile: [RptSettingsSection]
    var facts: RptFacts?

    private var o: RptPdfOptions { options }
    private var l: RptLang { options.lang }
    var isLong: Bool { days.count > 14 }

    private var period: String {
        guard let a = days.first?.date, let b = days.last?.date else { return "" }
        return RptFmt.range(a, b, l) + " " + RptFmt.year(b) + (isLong ? " · \(days.count) " + l.t("дни", "Tage", "days") : "")
    }

    /// The list is cheap to build: a page is only calculated when it is drawn.
    func pages() -> [Drawer] {
        guard !days.isEmpty else { return [] }
        let known = days.filter { $0.hasData }
        var out: [Drawer] = []
        if o.has(.summary) { out.append { self.summary($0) } }
        if let f = facts {
            var one: [Drawer] = []
            var two: [Drawer] = []
            if o.has(.fpu) { one.append { self.foodSection($0) } }
            if o.has(.compare) { one.append { self.compareSection($0, f) } }
            if o.has(.loop) { one.append { self.loopSection($0, f) } }
            if o.has(.boluses) { one.append { self.bolusSection($0, f) } }
            if o.has(.trend) { two.append { self.trendSection($0) } }
            if o.has(.real) { two.append { self.realSection($0, f) } }
            // Few parts share one page.
            let groups = one.count + two.count <= 3 ? [one + two] : [one, two]
            for g in groups where !g.isEmpty {
                out.append { page in
                    page.header(self.l.t("Периодът накратко", "Zeitraum im Überblick", "The period at a glance"), self.period)
                    for draw in g { draw(page) }
                }
            }
        }
        if o.has(.list) {
            if isLong {
                let weeks = RptWeek.split(days)
                for from in stride(from: 0, to: weeks.count, by: 13) {
                    let part = Array(weeks[from ..< min(from + 13, weeks.count)])
                    out.append { self.weekList($0, part) }
                }
            } else {
                out.append { self.dayList($0, self.days, title: self.l.t("По дни", "Nach Tagen", "By day")) }
            }
        }
        if isLong, o.weekPages {
            for week in RptWeek.split(days) where !week.average.days.isEmpty {
                out.append {
                    self.dayList($0, week.average.days, title: self.l.t("Седмица", "Woche", "Week"))
                }
            }
        }
        if isLong ? o.dayPages : o.has(.eachDay) {
            for d in known.reversed() { out.append { self.dayPage($0, d) } }
        }
        if o.has(.meals) { out.append { self.mealsPage($0) } }
        if o.has(.micros) || (o.has(.fpu) && isLong) { out.append { self.nutrientsPage($0) } }
        if o.has(.insulin) { out.append { self.insulinPage($0) } }
        if o.has(.algorithm) || o.has(.overrides) { out.append { self.algorithmPage($0) } }
        if o.has(.pump) || o.has(.errors) { out.append { self.pumpPage($0) } }
        if o.has(.profile) || o.has(.glossary) { out.append { self.profilePage($0) } }
        return out
    }

    func write() -> URL? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        guard let a = days.first?.date, let b = days.last?.date else { return nil }
        return RptPdfFile.write(
            pages(), options: options, name: "iAPS-\(l.t("otchet", "Bericht", "report"))-\(f.string(from: a))-\(f.string(from: b))"
        )
    }

    // MARK: Summary

    private func foodRow(_ kind: RptMealKind, _ a: RptAverage, _ p: RptPage) -> [String] {
        let list = a.meals(kind).map { $0.meal }
        let count = Double(max(1, list.count))
        func mean(_ v: (RptMeal) -> Double) -> Double { list.reduce(0) { $0 + v($1) } / count }
        var row = [kind.title(l), p.n(mean { $0.carbs }) + " g"]
        if o.has(.fpu) { row += [p.n(mean { $0.fpu }, 1), p.n(mean { $0.fpuGrams }) + " g"] }
        row.append(p.u(mean { $0.bolus }))
        return row
    }

    private func summary(_ p: RptPage) {
        let a = RptAverage(days)
        let ink = p.ink
        p.header(l.t("Отчет за терапията", "Therapiebericht", "Therapy report"), period)
        p.patientLine()
        p.heading(l.t("Време в диапазон", "Zeit im Zielbereich", "Time in range"))
        let z = a.stat.rounded
        p.pen.ring(72, p.y + 66, 52, 17, a.stat.zones, ink)
        p.pen.text("\(z[2])%", 72, p.y + 74, 27, .bold, ink.label, .center)
        p.pen.text(l.t("в диапазон", "im Bereich", "in range"), 72, p.y + 88, 8.5, .regular, ink.secondary, .center)
        let names = RptText.zoneNames(l)
        let ranges = RptText.zoneRanges(o.mmol, l)
        for i in 0 ..< 5 {
            let y = p.y + 20 + Double(i) * 24
            p.pen.circle(165, y - 3.5, 4.5, ink.zones[i])
            p.pen.text("\(z[i])%", 178, y, 13, .bold, ink.label)
            p.pen.text(names[i], 218, y, 10.5, .medium, ink.label)
            p.pen.text(ranges[i], 320, y, 9, .regular, ink.secondary)
            let minutes = a.stat.zones[i] * 14.4 * 60
            p.pen.text(
                RptFmt.duration(minutes, l) + " " + l.t("на ден", "pro Tag", "per day"), p.w, y, 9, .regular, ink.secondary, .right
            )
        }
        p.y += 138
        p.tiles([
            RptTile(title: l.t("Средна глюкоза", "Mittlere Glukose", "Average glucose"), value: p.g(a.stat.avg), unit: RptFmt.unit(o.mmol)),
            RptTile(title: "GMI", value: p.n(a.stat.gmi, 1), unit: "%"),
            RptTile(title: l.t("Вариация CV", "Variation CV", "Variation CV"), value: p.n(a.stat.cv), unit: "%"),
            RptTile(
                title: l.t("Дни в целта", "Tage im Ziel", "Days on target"), value: "\(a.goalDays(o.goals))",
                unit: l.t("от", "von", "of") + " \(a.glucoseDays)", color: ink.scoreText[2]
            )
        ])

        if isLong {
            p.heading(l.t("Как се променя", "Entwicklung", "How it changes"))
            let third = max(1, days.count / 3)
            let parts: [(String, [RptDay])] = [
                (l.t("Първите", "Erste", "First"), Array(days.prefix(third))),
                (l.t("Средните", "Mittlere", "Middle"), Array(days.dropFirst(third).dropLast(third))),
                (l.t("Последните", "Letzte", "Last"), Array(days.suffix(third)))
            ]
            p.table(
                [RptColumn(width: 133, right: false)] + [RptColumn](repeating: RptColumn(width: 65), count: 6),
                [
                    "", l.t("В диапазон", "Im Bereich", "In range"), l.t("Ниска", "Niedrig", "Low"),
                    l.t("Средна", "Mittel", "Average"), "GMI", l.t("Дни в целта", "Tage im Ziel", "On target"),
                    l.t("Инсулин", "Insulin", "Insulin")
                ],
                parts.map { part -> [String] in
                    let s = RptAverage(part.1)
                    let unit = l.t("дни", "Tage", "days")
                    return [
                        "\(part.0) \(part.1.count) \(unit)", "\(p.n(s.stat.inRange))%", "\(p.n(s.stat.low))%",
                        p.g(s.stat.avg), "\(p.n(s.stat.gmi, 1))%", "\(s.goalDays(o.goals)) / \(s.glucoseDays)", p.u(s.total)
                    ]
                }
            )
        } else {
            let shown = days.filter { $0.stat.samples > 0 }.suffix(14)
            if !shown.isEmpty {
                let step = p.w / Double(max(7, shown.count))
                for (i, d) in shown.enumerated() {
                    let x = step * (Double(i) + 0.5)
                    p.pen.face(x, p.y + 16, min(14, step * 0.38), d.stat.score(o.goals), ink)
                    p.pen.text(RptFmt.short(d.date, l), x, p.y + 42, 8.5, .medium, ink.label, .center)
                    p.pen.text(p.n(d.stat.inRange) + "%", x, p.y + 53, 8.5, .regular, ink.secondary, .center)
                }
                p.y += 62
                var text = RptText.goal(o.goals, l)
                if let best = a.bestDay {
                    let label = l.t("Най-добър ден", "Bester Tag", "Best day")
                    text += " \(label): \(RptFmt.short(best.date, l)), \(p.n(best.stat.inRange))%."
                }
                p.note(text)
            }
        }

        p.heading(l.t("Типичен ден", "Typischer Tag", "Typical day"))
        let top = p.y
        p.pen.grid(24, top, p.w - 30, 128, ink)
        let toY = p.pen.typical(a, 24, top, p.w - 30, 128, ink)
        for v in [70.0, 180.0, 250.0] { p.pen.text(p.g(v), 20, toY(v) + 3, 7, .regular, ink.secondary, .right) }
        p.pen.hours(24, top + 139, p.w - 30, ink)
        p.y += 146
        p.key([
            (ink.curve, l.t("средна линия", "mittlere Linie", "middle line")),
            (ink.curve.withAlphaComponent(0.4), l.t("половината от времето", "Hälfte der Zeit", "half of the time")),
            (ink.curve.withAlphaComponent(0.18), l.t("90% от времето", "90% der Zeit", "90% of the time"))
        ])

        let meals: [RptMealKind] = [.breakfast, .lunch, .dinner].filter { !a.meals($0).isEmpty }
        if !meals.isEmpty {
            p.heading(l.t("Храна, средно", "Essen, Mittelwerte", "Food, average"))
            var columns = [RptColumn(width: 133, right: false), RptColumn(width: 95)]
            var head = ["", l.t("Въглехидрати", "Kohlenhydrate", "Carbs")]
            var sum = [l.t("Общо на ден", "Gesamt pro Tag", "Total per day"), p.n(a.carbs) + " g"]
            if o.has(.fpu) {
                columns += [RptColumn(width: 80), RptColumn(width: 125)]
                head += [l.fpu, RptText.fpuAsCarbs(l)]
                sum += [p.n(a.fpu, 1), p.n(a.fpuGrams) + " g"]
            }
            columns.append(RptColumn(width: 90))
            head.append(l.t("Болус", "Bolus", "Bolus"))
            sum.append(p.u(a.bolus))
            p.table(columns, head, meals.map { foodRow($0, a, p) } + [sum], rowHeight: 13.5, boldLast: true)
        }
        if a.total != nil, p.y < RptPage.bottom - 52 {
            p.heading(l.t("Инсулин, средно на ден", "Insulin, Mittel pro Tag", "Insulin, average per day"))
            p.tiles(insulinTiles(a, p))
        }
    }

    private func insulinTiles(_ a: RptAverage, _ p: RptPage) -> [RptTile] {
        var out = [
            RptTile(title: l.t("Общо", "Gesamt", "Total"), value: p.u1(a.total), unit: "U"),
            RptTile(title: l.t("Базал", "Basal", "Basal"), value: p.u1(a.basal), unit: "U", color: p.ink.basal),
            RptTile(title: RptText.manual(l), value: p.u1(a.manual), unit: "U", color: p.ink.bolus),
            RptTile(title: RptText.automatic(l), value: p.u1(a.smb), unit: "U", color: p.ink.smb)
        ]
        if a.external > 0 {
            out.append(RptTile(title: l.t("Външен (писалка)", "Extern (Pen)", "External (pen)"), value: p.u1(a.external), unit: "U"))
        }
        return out
    }

    // MARK: Cards of the overview

    private func foodSection(_ p: RptPage) {
        let a = RptAverage(days)
        guard a.carbs + a.fat + a.protein > 0 else { return }
        let ink = p.ink
        p.heading(days.count == 1
            ? l.t("Хранене за деня", "Essen am Tag", "Food of the day")
            : l.t("Хранене, средно на ден", "Essen, Mittel pro Tag", "Food, average per day"))
        p.tiles([
            RptTile(title: l.t("Въглехидрати", "Kohlenhydrate", "Carbs"), value: p.n(a.carbs), unit: "g", color: ink.carbsText),
            RptTile(title: l.t("Мазнини", "Fett", "Fat"), value: p.n(a.fat), unit: "g"),
            RptTile(title: l.t("Белтъчини", "Eiweiß", "Protein"), value: p.n(a.protein), unit: "g"),
            RptTile(title: l.fpu, value: p.n(a.fpu, 1), color: ink.fpuText),
            RptTile(title: RptText.fpuAsCarbs(l), value: p.n(a.fpuGrams), unit: "g", color: ink.fpuText)
        ])
        p.table(
            [RptColumn(width: 223, right: false)] + [RptColumn](repeating: RptColumn(width: 100), count: 3),
            [
                l.t("Как iAPS ги превръща", "So rechnet iAPS um", "How iAPS converts them"),
                l.t("изядено", "gegessen", "eaten"), "kcal", l.fpu
            ],
            [
                [l.t("Мазнини (9 kcal на g)", "Fett (9 kcal pro g)", "Fat (9 kcal per g)"), p.n(a.fat) + " g", p.n(a.fat * 9), p.n(a.fat * 0.09, 1)],
                [
                    l.t("Белтъчини (4 kcal на g)", "Eiweiß (4 kcal pro g)", "Protein (4 kcal per g)"),
                    p.n(a.protein) + " g", p.n(a.protein * 4), p.n(a.protein * 0.04, 1)
                ]
            ],
            rowHeight: 14
        )
        p.y += 5
        let factor = RptText.factor(o.fpuFactor, l)
        let sum = RptText.foodSum(a, l)
        p.note(l.t(
            "100 kcal = 1 FPU = 10 g въглехидрати, умножено по фактора в iAPS (сега \(factor)). За алгоритъма общо: \(sum).",
            "100 kcal = 1 FPE = 10 g Kohlenhydrate, mal Faktor in iAPS (jetzt \(factor)). Für den Algorithmus gesamt: \(sum).",
            "100 kcal = 1 FPU = 10 g carbs, times the factor in iAPS (now \(factor)). Total for the algorithm: \(sum)."
        ))
    }

    private func compareSection(_ p: RptPage, _ f: RptFacts) {
        p.heading(RptCard.compare.title(l))
        let rows = f.compare(mmol: o.mmol, l)
        guard !rows.isEmpty, let a = f.previous.first?.date, let b = f.previous.last?.date else {
            p.note(l.t("Няма данни за двата периода.", "Nicht für beide Zeiträume Daten vorhanden.", "No data for both periods."))
            return
        }
        p.table(
            [RptColumn(width: 223, right: false)] + [RptColumn](repeating: RptColumn(width: 100), count: 3),
            ["", RptFmt.range(a, b, l, short: true), l.t("сега", "jetzt", "now"), l.t("разлика", "Unterschied", "change")],
            rows.map { [$0.title, $0.before, $0.now, $0.change] }, rowHeight: 14
        )
    }

    private func loopSection(_ p: RptPage, _ f: RptFacts) {
        p.heading(RptCard.loop.title(l))
        guard let s = f.loop else {
            p.note(RptText.noData(l))
            return
        }
        let top = p.y
        p.pen.text("\(s.percent)%", 0, top + 24, 24, .bold, s.percent >= 90 ? p.ink.scoreText[2] : p.ink.label)
        p.pen.text(l.t("от времето", "der Zeit", "of the time"), 0, top + 37, 8, .regular, p.ink.secondary)
        p.table(
            [RptColumn(width: 230, right: false), RptColumn(width: 193)], [],
            RptPauseReason.allCases.map { [$0.title(l), RptFmt.duration(s.seconds[$0] ?? 0, l)] }, x: 100, rowHeight: 13.5
        )
        p.y = max(p.y, top + 42)
    }

    private func bolusSection(_ p: RptPage, _ f: RptFacts) {
        p.heading(l.t("Болуси на ден, канюла и резервоар", "Boli pro Tag, Katheter und Reservoir", "Boluses per day, cannula and reservoir"))
        let b = f.boluses
        let unit = l.t("дни", "Tage", "days")
        p.tiles([
            RptTile(title: RptText.manual(l), value: b.map { p.n($0.manual, 1) } ?? "-", color: p.ink.bolus),
            RptTile(title: RptText.automatic(l), value: b.map { p.n($0.smb, 1) } ?? "-", color: p.ink.smb),
            RptTile(title: l.t("Прекъснати общо", "Abgebrochen gesamt", "Stopped, total"), value: b.map { "\($0.stopped.count)" } ?? "-"),
            RptTile(title: l.t("Канюла, средно", "Katheter, Mittel", "Cannula, average"), value: p.u1(RptFacts.mean(f.sites)), unit: unit),
            RptTile(title: l.t("Резервоар, средно", "Reservoir, Mittel", "Reservoir, average"), value: p.u1(RptFacts.mean(f.reservoirs)), unit: unit)
        ])
        sensorSection(p)
        let stopped = b?.stopped ?? []
        guard !stopped.isEmpty else { return }
        p.y += 4
        p.table(
            [RptColumn(width: 523, right: false)], [l.t("Прекъснати болуси", "Abgebrochene Boli", "Stopped boluses")],
            stopped.reversed().map { [RptText.stopped($0, l)] }, rowHeight: 13, bottom: min(RptPage.bottom, p.y + 170)
        )
    }

    /// The sensors that were in use in the period: when each was started and how long it has lasted
    private func sensorSection(_ p: RptPage) {
        guard let first = days.first?.date, let end = days.last?.end else { return }
        let spans = Array(RptSensor.spans(from: first, to: end).suffix(10))
        guard !spans.isEmpty else { return }
        p.heading(l.t("Пуснати сензори", "Gestartete Sensoren", "Sensors started"))
        for from in stride(from: 0, to: spans.count, by: 5) {
            let tiles = spans[from ..< min(from + 5, spans.count)].map { s -> RptTile in
                let isInUse = s.end == nil
                let lasted = l.t("изкара ", "hielt ", "lasted ") + p.n(s.days, 1) + " " + l.t("дни", "Tage", "days")
                return RptTile(
                    title: isInUse ? l.t("сега", "jetzt", "now") : lasted, value: RptFmt.numeric(s.start),
                    unit: RptFmt.time(s.start), color: isInUse ? p.ink.scoreText[2] : nil
                )
            }
            p.tiles(tiles, width: RptPage.width * Double(tiles.count) / 5)
        }
    }

    private func trendSection(_ p: RptPage) {
        let ink = p.ink
        let weekday = days.filter { !RptBlocks.isWeekend($0) }
        let weekend = days.filter { RptBlocks.isWeekend($0) }
        let second = o.economy ? ink.smb : ink.fpu
        p.heading(l.t(
            "Делник и уикенд: глюкоза на всеки 3 часа", "Werktag und Wochenende: Glukose alle 3 Stunden",
            "Weekday and weekend: glucose every 3 hours"
        ))
        let top = p.y
        let toY = p.pen.blocks(
            [RptBlockSet(days: weekday, color: ink.curve), RptBlockSet(days: weekend, color: second)], 24, top, p.w - 30, 175, ink
        )
        for v in [70.0, 180.0] { p.pen.text(p.g(v), 20, toY(v) + 3, 7, .regular, ink.secondary, .right) }
        p.pen.blockHours(24, top + 187, p.w - 30, ink, size: 7)
        p.y = top + 194
        p.key([(ink.curve, l.t("делник", "Werktag", "weekday")), (second, l.t("уикенд", "Wochenende", "weekend"))])
        p.note(l.t(
            "Кутията е половината от стойностите, чертата в нея е средната стойност, тънката линия е 80% от стойностите.",
            "Der Kasten ist die Hälfte der Werte, der Strich darin der mittlere Wert, die dünne Linie 80% der Werte.",
            "The box is half of the readings, the mark inside is the middle value, the thin line is 80% of the readings."
        ))
        let groups = [(RptTrendMode.weekday, weekday), (RptTrendMode.weekend, weekend)]
        p.table(
            [RptColumn(width: 133, right: false)] + [RptColumn](repeating: RptColumn(width: 78), count: 5),
            [
                "", l.t("В диапазон", "Im Bereich", "In range"), l.t("Ниска", "Niedrig", "Low"), l.t("Средна", "Mittel", "Average"),
                l.t("Инсулин", "Insulin", "Insulin"), l.t("Въглехидрати", "Kohlenhydrate", "Carbs")
            ],
            groups.map { g -> [String] in
                let a = RptAverage(g.1)
                let ok = a.stat.samples > 0
                return [
                    g.0.title(l), ok ? p.n(a.stat.inRange) + "%" : "-", ok ? p.n(a.stat.low) + "%" : "-", ok ? p.g(a.stat.avg) : "-",
                    p.u(a.total), a.carbs > 0 ? p.n(a.carbs) + " g" : "-"
                ]
            },
            rowHeight: 14.5
        )
    }

    private func realSection(_ p: RptPage, _ f: RptFacts) {
        p.heading(RptCard.real.title(l))
        let rows = f.real(mmol: o.mmol, l)
        guard !rows.isEmpty else {
            p.note(RptText.noData(l))
            return
        }
        let halved = f.context.insulinFactor != 1
        var columns = [RptColumn(width: 133, right: false), RptColumn(width: 100), RptColumn(width: 100), RptColumn(width: 80)]
        var head = [
            "", l.t("зададено", "eingestellt", "set"), l.t("реално, средно", "tatsächlich, Mittel", "real, average"),
            l.t("разлика", "Unterschied", "change")
        ]
        if halved {
            columns.append(RptColumn(width: 110))
            head.append(l.t("стои в iAPS", "steht in iAPS", "value in iAPS"))
        }
        p.table(columns, head, rows.map { r -> [String] in
            [r.title, r.text(r.planned), r.text(r.real), r.signed] + (halved ? [r.text(r.raw)] : [])
        }, rowHeight: 14.5)
        p.y += 5
        p.note(l.t(
            "Зададено е профилът, който е в iAPS в деня на отчета.", "Eingestellt ist das Profil, das am Tag des Berichts in iAPS steht.",
            "Set is the profile that is in iAPS on the day of the report."
        ))
    }

    // MARK: Lists

    private func dayList(_ p: RptPage, _ list: [RptDay], title: String) {
        let ink = p.ink
        let sub: String
        if let a = list.first?.date, let b = list.last?.date {
            sub = RptFmt.range(a, b, l) + " " + RptFmt.year(b)
        } else { sub = period }
        p.header(title, sub)
        let count = Double(max(1, list.count))
        let row = min(68, (RptPage.bottom - p.y - 60 - (count + 1) * 14.5) / count)
        let chart = row - 20
        for d in list {
            let top = p.y
            p.pen.text(RptFmt.short(d.date, l), 0, top + row * 0.36, 10.5, .bold, ink.label)
            if row > 44 {
                p.pen.text(p.n(d.carbs) + " g", 0, top + row * 0.36 + 13, 8.5, .regular, ink.secondary)
                if o.has(.fpu) { p.pen.text(p.n(d.fpu, 1) + " " + l.fpu, 0, top + row * 0.36 + 24, 8.5, .regular, ink.fpuText) }
            }
            let toY = p.pen.glucose(56, top + 5, 326, chart, d.points, ink, width: 1.3)
            if o.has(.fpu) { p.pen.dots(d, 56, 326, toY, ink, scale: 0.5) }
            for i in d.insulin {
                let x = 56 + d.fraction(i.date) * 326
                if i.kind == .smb { p.pen.rect(x - 0.7, top + row - 5 - min(10, i.units * 6), 1.4, min(10, i.units * 6), ink.smb) }
                else { p.pen.rect(x - 1.5, top + row - 5 - min(12, 2 + i.units), 3, min(12, 2 + i.units), ink.bolus, r: 1) }
            }
            for m in d.meals { p.pen.circle(56 + d.fraction(m.date) * 326, top + 6, 3, ink.meal) }
            if o.has(.errors) {
                for e in d.events where e.kind.isError { p.pen.triangle(56 + d.fraction(e.date) * 326, top + 9, 6, ink.error) }
            }
            if d.stat.samples > 0 {
                let score = d.stat.score(o.goals)
                p.pen.text(p.n(d.stat.inRange) + "%", 402, top + row * 0.42, 13.5, .bold, ink.scoreText[score])
                p.pen.text(p.g(d.stat.avg), 456, top + row * 0.42, 11.5, .semibold, ink.label)
                if row > 44 {
                    p.pen.text(l.t("в диапазон", "im Bereich", "in range"), 402, top + row * 0.42 + 13, 7.5, .regular, ink.secondary)
                    p.pen.text(l.t("средна", "Mittel", "average"), 456, top + row * 0.42 + 13, 7.5, .regular, ink.secondary)
                }
                p.pen.face(p.w - 11, top + row * 0.36, min(10, row * 0.28), score, ink)
            }
            p.pen.line(0, top + row, p.w, top + row, ink.line, 0.5)
            p.y += row
        }
        p.pen.hours(56, p.y + 9, 326, ink)
        p.y += 13
        var items = [(ink.meal, l.t("хранене", "Mahlzeit", "meal"))]
        if o.has(.fpu) { items.append((ink.fpu, l.fpu)) }
        items += [(ink.bolus, l.t("болус", "Bolus", "bolus")), (ink.smb, "SMB")]
        if o.has(.errors) { items.append((ink.error, l.t("грешка на помпата", "Pumpenfehler", "pump error"))) }
        p.key(items)
        var columns = [RptColumn(width: 55, right: false)] + [RptColumn](repeating: RptColumn(width: 55), count: 3)
        columns += [RptColumn(width: 50)]
        var head = [
            l.t("Ден", "Tag", "Day"), l.t("В диапазон", "Im Bereich", "In range"), l.t("Ниска", "Niedrig", "Low"),
            l.t("Средна", "Mittel", "Average"), l.carbsShort
        ]
        if o.has(.fpu) {
            columns.append(RptColumn(width: 40))
            head.append(l.fpu)
        }
        columns += [RptColumn](repeating: RptColumn(width: 53), count: 4)
        head += [l.t("Базал", "Basal", "Basal"), l.t("Ръчни", "Manuell", "Manual"), "SMB", l.t("Общо", "Gesamt", "Total")]
        let rows = list.map { d -> [String] in
            let ok = d.stat.samples > 0
            var r = [
                RptFmt.short(d.date, l), ok ? "\(p.n(d.stat.inRange))%" : "-", ok ? "\(p.n(d.stat.low))%" : "-",
                ok ? p.g(d.stat.avg) : "-", "\(p.n(d.carbs)) g"
            ]
            if o.has(.fpu) { r.append(p.n(d.fpu, 1)) }
            return r + [p.u(d.basalTotal), p.u(d.bolusTotal), p.u(d.smbTotal), p.u(d.insulinTotal)]
        }
        p.table(columns, head, rows, rowHeight: 14.2)
    }

    private func weekName(_ w: RptWeek) -> String { RptFmt.range(w.first, w.last, l, short: true) }

    private func weekList(_ p: RptPage, _ weeks: [RptWeek]) {
        let ink = p.ink
        p.header(l.t("По седмици", "Nach Wochen", "By week"), period)
        p.note(l.t(
            "Всеки ред е средният ден от седмицата. Процентът е времето в диапазон, до него е средната глюкоза.",
            "Jede Zeile ist der mittlere Tag der Woche. Die Prozentzahl ist die Zeit im Bereich, daneben die mittlere Glukose.",
            "Each line is the average day of the week. The percentage is the time in range, next to it the average glucose."
        ))
        for w in weeks {
            let a = w.average
            let top = p.y
            p.pen.text(weekName(w), 0, top + 19, 9.5, .semibold, ink.label, max: 98)
            if a.stat.samples > 0 {
                _ = p.pen.typical(a, 102, top + 2, 288, 27, ink, outer: false, width: 1.4)
                let score = a.stat.score(o.goals)
                p.pen.text(p.n(a.stat.inRange) + "%", 446, top + 20, 13, .bold, ink.scoreText[score], .right)
                p.pen.text(p.g(a.stat.avg), 486, top + 20, 10.5, .medium, ink.label, .right)
                p.pen.face(p.w - 10, top + 16, 9, score, ink)
            }
            p.pen.line(0, top + 31.5, p.w, top + 31.5, ink.line, 0.5)
            p.y += 32
        }
        p.pen.hours(102, p.y + 9, 288, ink)
        p.y += 14
        var columns = [RptColumn(width: 98, right: false), RptColumn(width: 52), RptColumn(width: 42), RptColumn(width: 58), RptColumn(width: 45)]
        var head = [
            l.t("Седмица", "Woche", "Week"), l.t("В диапазон", "Im Bereich", "In range"), l.t("Ниска", "Niedrig", "Low"),
            l.t("Дни в целта", "Tage im Ziel", "On target"), l.carbsShort
        ]
        if o.has(.fpu) {
            columns.append(RptColumn(width: 36))
            head.append(l.fpu)
        }
        columns += [RptColumn](repeating: RptColumn(width: 48), count: 4)
        head += [l.t("Базал", "Basal", "Basal"), l.t("Ръчни", "Manuell", "Manual"), "SMB", l.t("Общо", "Gesamt", "Total")]
        p.table(columns, head, weeks.map { w -> [String] in
            let a = w.average
            let ok = a.stat.samples > 0
            var r = [
                weekName(w), ok ? "\(p.n(a.stat.inRange))%" : "-", ok ? "\(p.n(a.stat.low))%" : "-",
                "\(a.goalDays(o.goals)) / \(a.glucoseDays)", p.n(a.carbs) + " g"
            ]
            if o.has(.fpu) { r.append(p.n(a.fpu, 1)) }
            return r + [p.u(a.basal), p.u(a.bolus), p.u(a.smb), p.u(a.total)]
        }, rowHeight: 14.2)
    }

    // MARK: One day

    private func dayPage(_ p: RptPage, _ d: RptDay) {
        let ink = p.ink
        p.header(RptFmt.long(d.date, l), RptFmt.year(d.date))
        let ok = d.stat.samples > 0
        var tiles = [
            RptTile(
                title: l.t("В диапазон", "Im Bereich", "In range"), value: ok ? p.n(d.stat.inRange) : "-", unit: "%",
                color: ok ? ink.scoreText[d.stat.score(o.goals)] : nil
            ),
            RptTile(title: l.t("Средна", "Mittel", "Average"), value: ok ? p.g(d.stat.avg) : "-", unit: RptFmt.unit(o.mmol)),
            RptTile(title: l.t("Въглехидрати", "Kohlenhydrate", "Carbs"), value: p.n(d.carbs), unit: "g", color: ink.carbsText)
        ]
        if o.has(.fpu) {
            tiles.append(RptTile(title: l.fpu, value: p.n(d.fpu, 1), unit: "= " + p.n(d.fpuGrams) + " g", color: ink.fpuText))
        }
        tiles += [
            RptTile(title: l.t("Базал", "Basal", "Basal"), value: p.u1(d.basalTotal), unit: "U", color: ink.basal),
            RptTile(title: RptText.manual(l), value: p.u1(d.bolusTotal), unit: "U", color: ink.bolus),
            RptTile(title: "SMB", value: p.u1(d.smbTotal), unit: "U", color: ink.smb),
            RptTile(title: l.t("Общо", "Gesamt", "Total"), value: p.u1(d.insulinTotal), unit: "U")
        ]
        p.tiles(tiles)

        let x = 24.0
        let w = p.w - 30
        let top = p.y + 4
        p.pen.grid(x, top + 22, w, 168, ink)
        let toY = p.pen.glucose(x, top + 22, w, 168, d.points, ink, width: 2, top: 324)
        for v in [70.0, 180.0, 250.0] { p.pen.text(p.g(v), x - 4, toY(v) + 3, 7, .regular, ink.secondary, .right) }
        for m in d.meals {
            let at = x + d.fraction(m.date) * w
            p.pen.line(at, top + 21, at, top + 296, ink.meal, 0.7, dash: true)
            p.pen.circle(at, top + 11, 9.5, ink.meal)
            p.pen.text(p.n(m.carbs), at, top + 14.2, 8.5, .bold, ink.mealText, .center)
        }
        if o.has(.fpu) { p.pen.dots(d, x, w, toY, ink) }
        if o.has(.overrides) { p.pen.plans(d, x, top + 26, w, toY, ink, l) }
        if o.has(.errors) || o.has(.pump) {
            for e in d.events where (e.kind.isError && o.has(.errors)) || (e.kind == .suspend && o.has(.pump)) {
                p.pen.triangle(x + d.fraction(e.date) * w, top + 178, 9, e.kind == .occlusion ? ink.error : ink.secondary)
            }
        }
        let bolusBase = top + 250
        p.pen.text(l.t("Болус и SMB", "Bolus und SMB", "Bolus and SMB"), 0, top + 204, 7.5, .semibold, ink.secondary)
        p.pen.line(x, bolusBase, x + w, bolusBase, ink.line)
        for i in d.insulin {
            let at = x + d.fraction(i.date) * w
            if i.kind == .smb {
                let h = min(34, i.units * 14)
                p.pen.rect(at - 1.2, bolusBase - h, 2.4, h, ink.smb, r: 0.6)
            } else {
                let h = min(38, max(3, i.units * 4))
                p.pen.rect(at - 3, bolusBase - h, 6, h, ink.bolus, r: 1.5)
                p.pen.text(p.u(i.units), at + 6, bolusBase - h + 7, 7.5, .semibold, ink.bolus)
            }
        }
        let basalBase = top + 296
        p.pen.text(l.t("Базал", "Basal", "Basal") + " U/h", 0, top + 262, 7.5, .semibold, ink.secondary)
        basalCurve(p, d.basalRates, x, basalBase, w, 32)
        p.pen.hours(x, top + 307, w, ink)
        p.y = top + 312
        var items = [(ink.meal, l.t("хранене (g)", "Mahlzeit (g)", "meal (g)"))]
        if o.has(.fpu) { items.append((ink.fpu, l.fpu)) }
        items += [(ink.bolus, l.t("болус", "Bolus", "bolus")), (ink.smb, "SMB"), (ink.basal, l.t("базал", "Basal", "basal"))]
        if o.has(.overrides), !d.overrides.isEmpty { items.append((ink.smb, "Override")) }
        if o.has(.overrides), !d.targets.isEmpty { items.append((ink.bolus, l.t("временна цел", "temporäres Ziel", "temp target"))) }
        if o.has(.errors), d.events.contains(where: { $0.kind == .occlusion }) {
            items.append((ink.error, l.t("запушване", "Verstopfung", "occlusion")))
        }
        p.key(items)

        // Rows get smaller on days with many entries, so everything stays on one page.
        let meals = Array(d.meals.prefix(9))
        let events = eventRows(d, p)
        let changes = d.isfChanges
        let showAlgo = o.has(.algorithm) && !changes.isEmpty
        let lower = max(min(events.count, 10), showAlgo ? 4 : 0)
        let count = Double(meals.isEmpty ? 0 : meals.count * 2 + 3) + Double(lower + 1)
        let height = min(14.2, max(9, (RptPage.bottom - p.y - 80) / count))

        if !meals.isEmpty {
            p.heading(l.t("Храна и инсулин", "Essen und Insulin", "Food and insulin"))
            var columns = [RptColumn(width: 62, right: false), RptColumn(width: 34, right: false)]
            var head = [l.t("Хранене", "Mahlzeit", "Meal"), l.t("Час", "Zeit", "Time")]
            let hasNotes = o.has(.notes)
            let hasFPU = o.has(.fpu)
            columns.append(RptColumn(width: hasFPU ? 129 : 220, right: false))
            head.append(hasNotes ? l.t("Какво съм ял", "Was gegessen", "What I ate") : "")
            columns.append(RptColumn(width: 40))
            head.append(l.carbsShort)
            if hasFPU {
                columns += [
                    RptColumn(width: 37), RptColumn(width: 37), RptColumn(width: 38), RptColumn(width: 32), RptColumn(width: 62)
                ]
                head += [
                    l.t("Мазн.", "Fett", "Fat"), l.t("Белт.", "Eiw.", "Prot."), l.t("Фибри", "Ballast.", "Fiber"), l.fpu,
                    RptText.fpuAsCarbs(l)
                ]
            }
            columns.append(RptColumn(width: 46))
            head.append(l.t("Болус", "Bolus", "Bolus"))
            func cells(_ a: [String], _ carbs: Double, _ fat: Double, _ prot: Double, _ fiber: Double, _ fpu: Double, _ grams: Double, _ bolus: Double?) -> [String] {
                var r = a + [p.n(carbs) + " g"]
                if hasFPU { r += ["\(p.n(fat)) g", "\(p.n(prot)) g", "\(p.n(fiber)) g", p.n(fpu, 1), "\(p.n(grams)) g"] }
                return r + [p.u(bolus)]
            }
            var rows = meals.map { m -> [String] in
                cells(
                    [m.kind.title(l), RptFmt.time(m.date), hasNotes ? m.note : ""],
                    m.carbs, m.fat, m.protein, m.fiber, m.fpu, m.fpuGrams, m.bolus
                )
            }
            rows.append(cells(
                [l.t("Общо", "Gesamt", "Total"), "", ""], d.carbs, d.fat, d.protein, d.fiber, d.fpu, d.fpuGrams, d.bolusTotal
            ))
            p.table(columns, head, rows, rowHeight: height, boldLast: true)

            p.heading(l.t("Глюкоза след хранене", "Glukose nach dem Essen", "Glucose after meals"))
            p.table(
                [
                    RptColumn(width: 163, right: false), RptColumn(width: 90), RptColumn(width: 90), RptColumn(width: 90),
                    RptColumn(width: 90)
                ],
                [
                    l.t("Хранене", "Mahlzeit", "Meal"), l.t("Преди", "Vorher", "Before"), l.t("Връх", "Spitze", "Peak"),
                    l.t("След 3 ч", "Nach 3 Std.", "After 3 h"), l.t("SMB до 3 ч", "SMB bis 3 Std.", "SMB in 3 h")
                ],
                meals.map { m -> [String] in
                    ["\(m.kind.title(l)), \(RptFmt.time(m.date))", p.g(m.before), p.g(m.peak), p.g(m.after3h), p.u(m.smb3h)]
                },
                rowHeight: height
            )
        }

        let start = p.y
        if !events.isEmpty {
            p.heading(l.t("Събития", "Ereignisse", "Events"))
            p.table(
                [RptColumn(width: 34, right: false), RptColumn(width: 120, right: false), RptColumn(width: 91, right: false)],
                [l.t("Час", "Zeit", "Time"), l.t("Какво", "Was", "What"), ""], events, rowHeight: height
            )
        }
        if showAlgo {
            p.y = start
            let left: Double = events.isEmpty ? 0 : 271
            let name = l.t("Алгоритъм", "Algorithmus", "Algorithm")
            p.heading("\(name): \(changes.count) " + l.t("смени на ISF", "ISF-Änderungen", "ISF changes"), x: left)
            let step = max(1, changes.count / 3)
            let few = stride(from: 0, to: changes.count, by: step).prefix(3).map { changes[$0] }
            p.table(
                [RptColumn(width: 42, right: false), RptColumn(width: 110), RptColumn(width: 100)],
                [l.t("Час", "Zeit", "Time"), "Ratio", "ISF"],
                few.map { c -> [String] in
                    let ratio = "\(p.n(c.fromRatio, 2)) → \(p.n(c.toRatio, 2))"
                    let isf = "\(p.g(c.fromIsf)) → \(p.g(c.toIsf))"
                    return [RptFmt.time(c.date), ratio, isf]
                },
                x: left, rowHeight: height
            )
        }
    }

    private func basalCurve(_ p: RptPage, _ rates: [Double], _ x: Double, _ base: Double, _ w: Double, _ h: Double) {
        p.pen.line(x, base, x + w, base, p.ink.line)
        guard !rates.isEmpty else { return }
        let scale = h / max(1.5, rates.max() ?? 1.5)
        var points = [CGPoint(x: x, y: base)]
        for (i, r) in rates.enumerated() {
            points.append(CGPoint(x: x + Double(i) / 288 * w, y: base - r * scale))
            points.append(CGPoint(x: x + Double(i + 1) / 288 * w, y: base - r * scale))
        }
        points.append(CGPoint(x: x + Double(rates.count) / 288 * w, y: base))
        p.pen.path(points, stroke: p.ink.basal, width: 0.6, fill: p.ink.basalFill)
    }

    private func eventRows(_ d: RptDay, _ p: RptPage) -> [[String]] {
        var list: [(Date, String, String)] = []
        for e in d.events where e.kind.isError ? o.has(.errors) : o.has(.pump) {
            list.append((e.date, e.kind.eventTitle(l), e.detail(l)))
        }
        if o.has(.overrides) {
            for v in d.overrides {
                let target = v.target.map { ", " + l.t("цел", "Ziel", "target") + " " + p.g($0) } ?? ""
                list.append((v.start, "Override: " + v.title(l), RptFmt.duration(v.end.timeIntervalSince(v.start), l) + target))
            }
            for t in d.targets {
                list.append((
                    t.start, l.t("Временна цел", "Temporäres Ziel", "Temp target") + " " + p.g(t.target),
                    RptFmt.duration(t.end.timeIntervalSince(t.start), l)
                ))
            }
        }
        return list.sorted { $0.0 < $1.0 }.map { [RptFmt.time($0.0), $0.1, $0.2] }
    }

    // MARK: Meals

    private func curve(_ items: [(day: RptDay, meal: RptMeal)]) -> [Double?] {
        // 5 minute steps from half an hour before until four hours after the meal
        var sums = [Double](repeating: 0, count: 55)
        var counts = [Int](repeating: 0, count: 55)
        for item in items {
            let from = item.meal.date.addingTimeInterval(-1800)
            var last = -1
            for g in item.day.glucose {
                let k = Int((g.date.timeIntervalSince(from) / 300).rounded())
                if k < 0 || k > 54 || k == last { continue }
                last = k
                sums[k] += g.mgdl
                counts[k] += 1
            }
        }
        return sums.indices.map { counts[$0] > 0 ? sums[$0] / Double(counts[$0]) : nil }
    }

    private func mealsPage(_ p: RptPage) {
        let ink = p.ink
        let a = RptAverage(days)
        p.header(l.t("Хранения", "Mahlzeiten", "Meals"), period)
        let kinds: [RptMealKind] = [.breakfast, .lunch, .dinner]
        for kind in kinds {
            let items = a.meals(kind)
            guard !items.isEmpty else { continue }
            let list = items.map { $0.meal }
            func mean(_ v: (RptMeal) -> Double?) -> Double? {
                let all = list.compactMap(v)
                return all.isEmpty ? nil : all.reduce(0, +) / Double(all.count)
            }
            p.heading(kind.title(l) + ", " + l.t("средно от", "Mittel aus", "average of") + " \(list.count)")
            var tiles = [
                RptTile(title: l.t("Въглехидрати", "Kohlenhydrate", "Carbs"), value: p.n(mean { $0.carbs } ?? 0), unit: "g", color: ink.carbsText)
            ]
            if o.has(.fpu) {
                tiles.append(RptTile(
                    title: l.fpu, value: p.n(mean { $0.fpu } ?? 0, 1), unit: "= " + p.n(mean { $0.fpuGrams } ?? 0) + " g", color: ink.fpuText
                ))
            }
            tiles += [
                RptTile(title: l.t("Болус", "Bolus", "Bolus"), value: p.u1(mean { $0.bolus }), unit: "U", color: ink.bolus),
                RptTile(title: l.t("Преди", "Vorher", "Before"), value: p.g(mean { $0.before })),
                RptTile(title: l.t("Връх", "Spitze", "Peak"), value: p.g(mean { $0.peak })),
                RptTile(title: l.t("След 3 ч", "Nach 3 Std.", "After 3 h"), value: p.g(mean { $0.after3h })),
                RptTile(title: l.t("SMB до 3 ч", "SMB bis 3 Std.", "SMB in 3 h"), value: p.u1(mean { $0.smb3h }), unit: "U", color: ink.smb)
            ]
            p.tiles(tiles)

            let x = 24.0
            let w = p.w - 30
            let h = 108.0
            let top = p.y + 2
            let toY: (Double) -> Double = { v in top + h - (min(290, max(50, v)) - 50) / 240 * h }
            p.pen.rect(x, toY(180), w, toY(70) - toY(180), ink.band, r: 2)
            for v in [70.0, 180.0] { p.pen.text(p.g(v), 20, toY(v) + 3, 7, .regular, ink.secondary, .right) }
            func draw(_ values: [Double?], _ color: UIColor, _ width: Double) {
                p.pen.path(values.enumerated().compactMap { i, v in
                    v.map { CGPoint(x: x + Double(i) / 54 * w, y: toY($0)) }
                }, stroke: color, width: width)
            }
            let thin = ink.curve.withAlphaComponent(0.45)
            if isLong {
                for week in RptWeek.split(days) { draw(curve(week.average.meals(kind)), thin, 0.9) }
            } else {
                for item in items { draw(curve([item]), thin, 0.9) }
            }
            draw(curve(items), ink.curve, 2.6)
            p.pen.line(x + w * 6 / 54, top, x + w * 6 / 54, top + h, ink.meal, 1.2, dash: true)
            for k in 0 ..< 5 {
                let text = k == 0 ? l.t("хранене", "Mahlzeit", "meal") : "+\(k) " + l.t("ч", "Std.", "h")
                p.pen.text(text, min(x + w - 10, x + w * Double(6 + k * 12) / 54), top + h + 12, 7.5, .regular, ink.secondary, .center)
            }
            p.y = top + h + 18
        }
        if a.days.allSatisfy({ $0.meals.isEmpty }) {
            p.note(RptText.noData(l))
        } else {
            p.key([
                (ink.curve, l.t("средно", "Mittelwert", "average")),
                (
                    ink.curve.withAlphaComponent(0.45),
                    isLong ? l.t("всяка седмица, средно", "jede Woche, Mittel", "each week, average")
                        : l.t("всяко хранене поотделно", "jede Mahlzeit einzeln", "each single meal")
                )
            ])
        }
    }

    // MARK: Nutrients

    private func nutrientsPage(_ p: RptPage) {
        let ink = p.ink
        let a = RptAverage(days)
        p.header(l.t("Хранителни вещества", "Nährstoffe", "Nutrients"), period)
        p.heading(l.t("Средно на ден", "Mittel pro Tag", "Average per day"))
        var tiles = [RptTile(title: l.t("Въглехидрати", "Kohlenhydrate", "Carbs"), value: p.n(a.carbs), unit: "g", color: ink.carbsText)]
        if o.has(.fpu) {
            tiles += [
                RptTile(title: l.t("Мазнини", "Fett", "Fat"), value: p.n(a.fat), unit: "g"),
                RptTile(title: l.t("Белтъчини", "Eiweiß", "Protein"), value: p.n(a.protein), unit: "g"),
                RptTile(title: l.t("Фибри", "Ballaststoffe", "Fiber"), value: p.n(a.fiber), unit: "g"),
                RptTile(title: l.fpu, value: p.n(a.fpu, 1), color: ink.fpuText),
                RptTile(title: l.t("Енергия", "Energie", "Energy"), value: p.n(a.kcal), unit: "kcal")
            ]
        }
        p.tiles(tiles)
        if o.has(.fpu) {
            let columns = [RptColumn(width: 133, right: false)] + [RptColumn](repeating: RptColumn(width: 65), count: 6)
            let head = [
                isLong ? l.t("Седмица, средно на ден", "Woche, Mittel pro Tag", "Week, average per day") : l.t("Ден", "Tag", "Day"),
                l.carbsShort, l.t("Мазнини", "Fett", "Fat"), l.t("Белтъчини", "Eiweiß", "Protein"),
                l.t("Фибри", "Ballaststoffe", "Fiber"), l.fpu, l.t("Енергия", "Energie", "Energy")
            ]
            func row(_ name: String, _ c: Double, _ f: Double, _ b: Double, _ i: Double, _ u: Double, _ k: Double) -> [String] {
                [name, "\(p.n(c)) g", "\(p.n(f)) g", "\(p.n(b)) g", "\(p.n(i)) g", p.n(u, 1), "\(p.n(k)) kcal"]
            }
            var rows: [[String]] = []
            if isLong {
                for w in RptWeek.split(days) {
                    let v = w.average
                    rows.append(row(weekName(w), v.carbs, v.fat, v.protein, v.fiber, v.fpu, v.kcal))
                }
            } else {
                for d in days { rows.append(row(RptFmt.short(d.date, l), d.carbs, d.fat, d.protein, d.fiber, d.fpu, d.kcal)) }
            }
            p.table(columns, head, rows, rowHeight: 14.2, bottom: o.has(.micros) ? 420 : RptPage.bottom)
        }
        guard o.has(.micros) else { return }
        p.heading(l.t("Витамини и минерали, средно на ден", "Vitamine und Mineralstoffe, Mittel pro Tag", "Vitamins and minerals, average per day"))
        if a.micros.isEmpty {
            p.note(RptText.noMicros(l))
            return
        }
        let top = p.y
        for (column, list) in [RptNutrients.vitamins, RptNutrients.minerals].enumerated() {
            let x = Double(column) * 275
            for (i, n) in list.enumerated() {
                let y = top + 12 + Double(i) * 24
                let amount = a.micros[n] ?? 0
                let r = o.person.reference(n)
                let percent = r.value > 0 ? amount / r.value * 100 : 0
                p.pen.text(RptNutrients.name(n, l), x, y, 9.5, .medium, ink.label, max: 130)
                p.pen.text(p.n(percent) + "%", x + 172, y, 9.5, .bold, ink.label, .right)
                p.pen.text(RptNutrients.amount(amount, l) + " " + r.unit, x + 248, y, 9, .regular, ink.secondary, .right)
                p.pen.rect(x, y + 5, 248, 4.5, ink.line, r: 2.2)
                p.pen.rect(x, y + 5, min(248, 248 * percent / 100), 4.5, ink.levels[RptNutrients.level(n, percent)], r: 2.2)
            }
        }
        p.y = top + 12 + 13 * 24
        p.note(RptText.microsNote(l))
    }

    // MARK: Insulin

    private func insulinPage(_ p: RptPage) {
        let ink = p.ink
        let a = RptAverage(days)
        p.header(l.t("Инсулин", "Insulin", "Insulin"), period)
        guard let total = a.total, total > 0 else {
            p.note(RptText.noData(l))
            return
        }
        struct Bar {
            let name: String
            let basal: Double
            let bolus: Double
            let smb: Double
            var total: Double { basal + bolus + smb }
        }
        var bars: [Bar] = []
        if isLong {
            for w in RptWeek.split(days).reversed() {
                guard let b = w.average.basal else { continue }
                bars.append(Bar(name: RptFmt.numeric(w.first), basal: b, bolus: w.average.bolus ?? 0, smb: w.average.smb ?? 0))
            }
            bars = Array(bars.suffix(27))
        } else {
            for d in days where d.insulinTotal != nil {
                bars.append(Bar(
                    name: RptFmt.short(d.date, l), basal: d.basalTotal ?? 0, bolus: d.bolusTotal ?? 0, smb: d.smbTotal ?? 0
                ))
            }
        }
        p.heading(isLong
            ? l.t("Средно на ден за всяка седмица, U", "Mittel pro Tag für jede Woche, U", "Average per day for each week, U")
            : l.t("Общо на ден, U", "Gesamt pro Tag, U", "Total per day, U"))
        let h = 210.0
        let highest = max(1, bars.map { $0.total }.max() ?? 1)
        let step = min(p.w / Double(max(1, bars.count)), 75)
        let width = min(42, step * 0.86)
        let base = p.y + h + 14
        for (i, b) in bars.enumerated() {
            let x = Double(i) * step + (step - width) / 2
            var y = base
            let parts: [(Double, UIColor)] = [(b.basal, ink.basal), (b.bolus, ink.bolus), (b.smb, ink.smb)]
            for part in parts {
                let size = part.0 / highest * h
                y -= size
                p.pen.rect(x, y, width, size - 1.2, part.1, r: 3)
                if size > 13, width > 22 {
                    p.pen.text(p.n(part.0, 1), x + width / 2, y + size / 2 + 3, 8.5, .semibold, .white, .center)
                }
            }
            if width > 16 { p.pen.text(p.n(b.total, 1), x + width / 2, y - 5, 9, .bold, ink.label, .center) }
            p.pen.text(b.name, x + width / 2, base + 13, min(9, step * 0.24), .regular, ink.secondary, .center)
        }
        p.y = base + 20
        p.key([(ink.basal, l.t("базал", "Basal", "basal")), (ink.bolus, l.t("ръчни болуси", "manuelle Boli", "manual boluses")), (ink.smb, l.t("автоматични (SMB)", "automatisch (SMB)", "automatic (SMB)"))])
        if isLong {
            p.note(l.t(
                "Под всяка колона е първият ден от седмицата.", "Unter jeder Säule steht der erste Tag der Woche.",
                "The date under each bar is the first day of the week."
            ))
        }
        p.heading(l.t("Средно за периода", "Mittel im Zeitraum", "Average of the period"))
        p.tiles(insulinTiles(a, p))
        let perUnit = (a.bolus ?? 0) > 0 ? p.n(a.carbs / (a.bolus ?? 1), 1) : "-"
        p.tiles([
            RptTile(title: l.t("Базал", "Basal", "Basal"), value: p.n((a.basal ?? 0) / total * 100), unit: "%", color: ink.basal),
            RptTile(title: RptText.manual(l), value: p.n((a.bolus ?? 0) / total * 100), unit: "%", color: ink.bolus),
            RptTile(title: "SMB", value: p.n((a.smb ?? 0) / total * 100), unit: "%", color: ink.smb),
            RptTile(title: l.t("Грама на 1 U болус", "Gramm pro 1 U Bolus", "Grams per 1 U bolus"), value: perUnit, unit: "g")
        ])

        let full = days.filter { $0.basalRates.count >= 276 }
        guard !full.isEmpty else { return }
        p.heading(l.t("Базал: зададен и реално подаден", "Basal: eingestellt und tatsächlich", "Basal: scheduled and delivered"))
        let x = 24.0
        let w = p.w - 30
        let bottom = p.y + 112
        let mean = (0 ..< 288).map { i -> Double in
            let v = full.filter { i < $0.basalRates.count }.map { $0.basalRates[i] }
            return v.isEmpty ? 0 : v.reduce(0, +) / Double(v.count)
        }
        let context = RptContext(basal: o.scheduled)
        let planned = (0 ..< 288).map { context.scheduledRate(minute: $0 * 5) }
        let maximum = max(1, mean.max() ?? 1, planned.max() ?? 1) * 1.1
        let scale = 104 / maximum
        for v in [0, maximum / 2, maximum] {
            p.pen.line(x, bottom - v * scale, x + w, bottom - v * scale, ink.line)
            p.pen.text(p.n(v, 1), 20, bottom - v * scale + 3, 7, .regular, ink.secondary, .right)
        }
        func steps(_ v: [Double]) -> [CGPoint] {
            v.enumerated().flatMap { i, r in [
                CGPoint(x: x + Double(i) / 288 * w, y: bottom - r * scale),
                CGPoint(x: x + Double(i + 1) / 288 * w, y: bottom - r * scale)
            ] }
        }
        p.pen.path(
            [CGPoint(x: x, y: bottom)] + steps(mean) + [CGPoint(x: x + w, y: bottom)],
            stroke: ink.basal, width: 0.8, fill: ink.basalFill
        )
        p.pen.path(steps(planned), stroke: ink.label, width: 1.6)
        p.pen.hours(x, bottom + 12, w, ink)
        p.y = bottom + 18
        p.key([
            (ink.label, l.t("зададен в профила", "im Profil eingestellt", "scheduled in the profile")),
            (ink.basal, l.t("реално подаден, средно", "tatsächlich, Mittel", "delivered, average"))
        ])
    }

    // MARK: Algorithm

    private func algorithmPage(_ p: RptPage) {
        let ink = p.ink
        p.header(l.t("Алгоритъм", "Algorithmus", "Algorithm"), period)
        let a = RptAverage(days)
        let hasLog = a.days.contains { !$0.algo.isEmpty }
        if o.has(.algorithm) {
            if !hasLog {
                p.note(RptText.noData(l))
            } else if isLong {
                p.note(l.t(
                    "Линията е средното за седмицата, светлата колона е от най-ниската до най-високата стойност.",
                    "Die Linie ist das Wochenmittel, die helle Säule reicht vom niedrigsten bis zum höchsten Wert.",
                    "The line is the average of the week, the light bar goes from the lowest to the highest value."
                ))
                let weeks = Array(RptWeek.split(days).reversed())
                weekRanges(p, weeks, "ISF, \(RptFmt.unit(o.mmol)) " + l.t("на 1 U", "pro 1 U", "per 1 U"), ink.curve, { $0.isf }, { p.g($0) })
                weekRanges(p, weeks, "Ratio", ink.smb, { $0.ratio }, { p.n($0, 2) })
                p.table(
                    [RptColumn(width: 133, right: false), RptColumn(width: 80), RptColumn(width: 80), RptColumn(width: 130), RptColumn(width: 100)],
                    [
                        l.t("Седмица", "Woche", "Week"), l.t("ISF средно", "ISF Mittel", "ISF average"),
                        l.t("Ratio средно", "Ratio Mittel", "Ratio average"),
                        l.t("Смени на ISF на ден", "ISF-Änderungen pro Tag", "ISF changes per day"),
                        l.t("SMB на ден", "SMB pro Tag", "SMB per day")
                    ],
                    weeks.reversed().map { w -> [String] in
                        let list = w.average.days.filter { !$0.algo.isEmpty }
                        let count = Double(max(1, list.count))
                        var doses = 0
                        var changes = 0
                        for d in list {
                            doses += d.algo.filter { $0.smb > 0 }.count
                            changes += d.isfChanges.count
                        }
                        let isf = w.average.algoRange { $0.isf }
                        let ratio = w.average.algoRange { $0.ratio }
                        let isfText = isf == nil ? "-" : p.g(isf?.1)
                        let ratioText = ratio == nil ? "-" : p.n(ratio?.1 ?? 1, 2)
                        return [weekName(w), isfText, ratioText, p.n(Double(changes) / count), p.n(Double(doses) / count)]
                    },
                    rowHeight: 13.5, bottom: RptPage.bottom - (o.has(.overrides) ? 110 : 0)
                )
            } else {
                p.note(l.t(
                    "Ето какво е променял алгоритъмът сам.", "Das hat der Algorithmus selbst angepasst.",
                    "This is what the algorithm changed on its own."
                ))
                log(p, "ISF, \(RptFmt.unit(o.mmol)) " + l.t("на 1 U", "pro 1 U", "per 1 U"), ink.curve, { $0.isf }, { p.g($0) })
                log(p, "Ratio", ink.smb, { $0.ratio }, { p.n($0, 2) })
                log(p, l.t("Цел", "Ziel", "Target") + ", " + RptFmt.unit(o.mmol), ink.bolus, { $0.target }, { p.g($0) })
                p.table(
                    [
                        RptColumn(width: 103, right: false), RptColumn(width: 70), RptColumn(width: 100), RptColumn(width: 100),
                        RptColumn(width: 100), RptColumn(width: 50)
                    ],
                    [
                        l.t("Ден", "Tag", "Day"), l.t("Цикли", "Zyklen", "Loops"), l.t("Смени на ISF", "ISF-Änderungen", "ISF changes"),
                        "ISF", "Ratio", "SMB"
                    ],
                    days.filter { !$0.algo.isEmpty }.map { d -> [String] in
                        let one = RptAverage([d])
                        var isf = "-"
                        var ratio = "-"
                        if let r = one.algoRange({ $0.isf }) { isf = "\(p.g(r.0)) - \(p.g(r.2))" }
                        if let r = one.algoRange({ $0.ratio }) { ratio = "\(p.n(r.0, 2)) - \(p.n(r.2, 2))" }
                        let doses = d.algo.filter { $0.smb > 0 }.count
                        return [RptFmt.short(d.date, l), "\(d.algo.count)", "\(d.isfChanges.count)", isf, ratio, "\(doses)"]
                    },
                    rowHeight: 13.5, bottom: RptPage.bottom - (o.has(.overrides) ? 110 : 0)
                )
            }
        }
        if o.has(.overrides) { overrides(p) }
    }

    /// Curve of one value over all days of the period.
    private func log(
        _ p: RptPage, _ title: String, _ color: UIColor, _ value: (RptAlgo) -> Double, _ text: (Double) -> String
    ) {
        let ink = p.ink
        guard let r = RptAverage(days).algoRange(value) else { return }
        p.heading(title + ": " + text(r.0) + " - " + text(r.2))
        let x = 28.0
        let w = p.w - 34
        let h = 84.0
        let pad = max((r.2 - r.0) * 0.12, r.2 * 0.03)
        let lo = r.0 - pad
        let hi = r.2 + pad
        let top = p.y
        let toY: (Double) -> Double = { top + h - ($0 - lo) / (hi - lo) * h }
        for v in [lo, (lo + hi) / 2, hi] {
            p.pen.line(x, toY(v), x + w, toY(v), ink.line)
            p.pen.text(text(v), x - 4, toY(v) + 3, 7, .regular, ink.secondary, .right)
        }
        let step = w / Double(days.count)
        for (i, d) in days.enumerated() {
            let left = x + Double(i) * step
            p.pen.line(left, top, left, top + h, ink.line)
            p.pen.text(RptFmt.short(d.date, l), left + step / 2, top + h + 11, 7.5, .regular, ink.secondary, .center, max: step)
            var points: [CGPoint] = []
            var before = -1.0
            for e in d.algo where value(e) > 0 {
                let f = d.fraction(e.date)
                if f - before > 0.03 {
                    p.pen.path(points, stroke: color, width: 1.3)
                    points = []
                }
                let y = toY(value(e))
                if let last = points.last { points.append(CGPoint(x: left + f * step, y: Double(last.y))) }
                points.append(CGPoint(x: left + f * step, y: y))
                before = f
            }
            p.pen.path(points, stroke: color, width: 1.3)
        }
        p.y = top + h + 14
    }

    private func weekRanges(
        _ p: RptPage, _ weeks: [RptWeek], _ title: String, _ color: UIColor,
        _ value: (RptAlgo) -> Double, _ text: (Double) -> String
    ) {
        let ink = p.ink
        let ranges = weeks.map { $0.average.algoRange(value) }
        let known = ranges.compactMap { $0 }
        guard let low = known.map({ $0.0 }).min(), let high = known.map({ $0.2 }).max() else { return }
        p.heading(title)
        let h = 92.0
        let x = 28.0
        let w = p.w - 30
        let top = p.y
        let pad = max((high - low) * 0.1, high * 0.03)
        let lo = low - pad
        let hi = high + pad
        let toY: (Double) -> Double = { top + h - ($0 - lo) / (hi - lo) * h }
        for v in [lo, (lo + hi) / 2, hi] {
            p.pen.line(x, toY(v), x + w, toY(v), ink.line)
            p.pen.text(text(v), x - 4, toY(v) + 3, 7, .regular, ink.secondary, .right)
        }
        let step = w / Double(max(1, weeks.count))
        var points: [CGPoint] = []
        for (i, r) in ranges.enumerated() {
            let at = x + (Double(i) + 0.5) * step
            if weeks.count <= 16 || i % 4 == 0 {
                p.pen.text(RptFmt.numeric(weeks[i].first), at, top + h + 11, 7.5, .regular, ink.secondary, .center)
            }
            guard let v = r else { continue }
            let half = min(7, step * 0.35)
            p.pen.rect(at - half, toY(v.2), half * 2, toY(v.0) - toY(v.2), color.withAlphaComponent(0.25), r: 4)
            points.append(CGPoint(x: at, y: toY(v.1)))
        }
        p.pen.path(points, stroke: color, width: 2)
        for q in points { p.pen.circle(Double(q.x), Double(q.y), 3, color) }
        p.y = top + h + 16
    }

    private func overrides(_ p: RptPage) {
        p.heading(l.t("Override и временни цели", "Override und temporäre Ziele", "Overrides and temp targets"))
        // An entry that runs past midnight is listed with both days, here it counts once.
        var seen = Set<String>()
        struct Item {
            let start: Date
            let name: String
            let percent: String
            let target: String
            let length: TimeInterval
        }
        var list: [Item] = []
        let same = l.t("без промяна", "unverändert", "unchanged")
        for d in days {
            for v in d.overrides where seen.insert("o\(v.start.timeIntervalSince1970)").inserted {
                list.append(Item(
                    start: v.start, name: "Override" + (v.name.isEmpty ? "" : ": " + v.name), percent: p.n(v.percent) + "%",
                    target: v.target.map { p.g($0) + " " + RptFmt.unit(o.mmol) } ?? same, length: v.end.timeIntervalSince(v.start)
                ))
            }
            for t in d.targets where seen.insert("t\(t.start.timeIntervalSince1970)").inserted {
                list.append(Item(
                    start: t.start, name: l.t("Временна цел", "Temporäres Ziel", "Temp target"), percent: same,
                    target: p.g(t.target) + " " + RptFmt.unit(o.mmol), length: t.end.timeIntervalSince(t.start)
                ))
            }
        }
        if list.isEmpty {
            p.note(l.t("Няма записани.", "Keine Einträge.", "None recorded."))
            return
        }
        let insulin = l.t("Инсулин", "Insulin", "Insulin")
        let target = l.t("Цел", "Ziel", "Target")
        let what = l.t("Какво", "Was", "What")
        if isLong {
            var groups: [String: [Item]] = [:]
            for i in list { groups[i.name + "|" + i.percent + "|" + i.target, default: []].append(i) }
            let rows = groups.values.sorted { $0.count > $1.count }.map { g -> [String] in
                [g[0].name, g[0].percent, g[0].target, "\(g.count)", RptFmt.duration(g.reduce(0) { $0 + $1.length }, l)]
            }
            p.table(
                [RptColumn(width: 163, right: false)] + [RptColumn](repeating: RptColumn(width: 90), count: 4),
                [what, insulin, target, l.t("Колко пъти", "Anzahl", "How often"), l.t("Общо време", "Gesamtzeit", "Total time")],
                rows, rowHeight: 13.5
            )
        } else {
            p.table(
                [
                    RptColumn(width: 60, right: false), RptColumn(width: 50, right: false), RptColumn(width: 143, right: false),
                    RptColumn(width: 80), RptColumn(width: 95), RptColumn(width: 95)
                ],
                [
                    l.t("Ден", "Tag", "Day"), l.t("Начало", "Beginn", "Start"), what, insulin, target,
                    l.t("Колко време", "Dauer", "Duration")
                ],
                list.sorted { $0.start < $1.start }.map {
                    [RptFmt.short($0.start, l), RptFmt.time($0.start), $0.name, $0.percent, $0.target, RptFmt.duration($0.length, l)]
                },
                rowHeight: 13.5
            )
        }
    }

    // MARK: Pump

    private var pumpKinds: [RptEventKind] {
        RptEventKind.allCases.filter { $0.isError ? o.has(.errors) : o.has(.pump) }
    }

    private func pumpPage(_ p: RptPage) {
        let ink = p.ink
        let a = RptAverage(days)
        p.header(l.t("Помпа", "Pumpe", "Pump"), period)
        let kinds = pumpKinds
        let top = p.y
        if let image = UIImage(named: "DanaIPump") {
            let h = 128.0
            image.draw(in: CGRect(x: 0, y: top, width: h * Double(image.size.width / max(1, image.size.height)), height: h))
        }
        p.pen.text("Dana-i", 92, top + 24, 20, .bold, ink.label)
        p.pen.text("BLE5", 92, top + 38, 9, .regular, ink.secondary)
        p.y = top + 48
        for row in stride(from: 0, to: kinds.count, by: 4) {
            let part = kinds[row ..< min(row + 4, kinds.count)]
            p.tiles(
                part.map { RptTile(title: $0.title(l), value: "\(a.events($0))", color: RptText.eventColor($0, ink)) },
                x: 92, width: (p.w - 92) * Double(part.count) / 4
            )
        }
        p.y = max(p.y, top + 136)

        if isLong {
            let archived = Double(max(1, a.days.count))
            func every(_ k: RptEventKind) -> String {
                let spans = k == .site ? facts?.sites : facts?.reservoirs
                if let days = RptFacts.mean(spans ?? []) { return p.n(days, 1) }
                return a.events(k) > 0 ? p.n(archived / Double(a.events(k)), 1) : "-"
            }
            if o.has(.pump) {
                p.heading(l.t("Средно", "Im Mittel", "On average"))
                let unit = l.t("дни", "Tage", "days")
                p.tiles([
                    RptTile(title: l.t("Нов сет на", "Neuer Katheter alle", "New set every"), value: every(.site), unit: unit),
                    RptTile(title: l.t("Нов резервоар на", "Neues Reservoir alle", "New reservoir every"), value: every(.reservoir), unit: unit)
                ])
            }
            p.heading(l.t("По седмици", "Nach Wochen", "By week"))
            p.table(
                [RptColumn(width: 110, right: false)] +
                    [RptColumn](repeating: RptColumn(width: 413 / Double(max(1, kinds.count))), count: kinds.count),
                [l.t("Седмица", "Woche", "Week")] + kinds.map { $0.title(l) },
                RptWeek.split(days).map { w in
                    [weekName(w)] + kinds.map { w.average.events($0) == 0 ? "" : "\(w.average.events($0))" }
                }
            )
            return
        }
        p.heading(l.t("През периода", "Im Zeitraum", "During the period"))
        let x = 92.0
        let w = p.w - x
        let start = p.y
        let step = w / Double(days.count)
        for (i, d) in days.enumerated() {
            let left = x + Double(i) * step
            p.pen.line(left, start, left, start + Double(kinds.count) * 22, ink.line)
            p.pen.text(
                RptFmt.short(d.date, l), left + step / 2, start + Double(kinds.count) * 22 + 11, 8, .regular, ink.secondary, .center, max: step
            )
            for (k, kind) in kinds.enumerated() {
                for e in d.events where e.kind == kind {
                    p.pen.circle(left + d.fraction(e.date) * step, start + Double(k) * 22 + 11, 5, RptText.eventColor(kind, ink))
                }
            }
        }
        for (k, kind) in kinds.enumerated() {
            p.pen.text(kind.title(l), 0, start + Double(k) * 22 + 14, 9, .medium, ink.label, max: 88)
            p.pen.line(x, start + Double(k) * 22 + 11, p.w, start + Double(k) * 22 + 11, ink.line, 0.4)
        }
        p.y = start + Double(kinds.count) * 22 + 18
        p.heading(l.t("Всички събития", "Alle Ereignisse", "All events"))
        let rows = days.flatMap { d in
            d.events.filter { kinds.contains($0.kind) }.map {
                [RptFmt.short($0.date, l), RptFmt.time($0.date), $0.kind.eventTitle(l), $0.detail(l)]
            }
        }
        if rows.isEmpty { p.note(l.t("Няма записани.", "Keine Einträge.", "None recorded.")) } else {
            p.table(
                [
                    RptColumn(width: 70, right: false), RptColumn(width: 55, right: false), RptColumn(width: 180, right: false),
                    RptColumn(width: 218, right: false)
                ],
                [l.t("Ден", "Tag", "Day"), l.t("Час", "Zeit", "Time"), l.t("Събитие", "Ereignis", "Event"), l.t("Подробности", "Details", "Details")],
                rows, rowHeight: 13.5
            )
        }
    }

    // MARK: Profile and glossary

    private func profilePage(_ p: RptPage) {
        let showProfile = o.has(.profile)
        p.header(
            showProfile ? l.t("Профил и речник", "Profil und Glossar", "Profile and glossary") : l.t("Речник", "Glossar", "Glossary"),
            period
        )
        if showProfile {
            let sections = Array(profile.prefix(4))
            let top = p.y
            var lowest = top
            for (i, s) in sections.enumerated() where i % 2 == 0 {
                sectionTable(p, s, x: 0)
                lowest = max(lowest, p.y)
            }
            p.y = top
            for (i, s) in sections.enumerated() where i % 2 == 1 {
                sectionTable(p, s, x: 274)
                lowest = max(lowest, p.y)
            }
            p.y = lowest
        }
        guard o.has(.glossary) else { return }
        p.heading(l.t("Какво значат думите", "Was die Begriffe bedeuten", "What the words mean"))
        p.table(
            [RptColumn(width: 95, right: false), RptColumn(width: 428, right: false)], [],
            RptText.glossary(l, mmol: o.mmol, factor: o.fpuFactor).map { [$0.0, $0.1] }
        )
    }

    private func sectionTable(_ p: RptPage, _ s: RptSettingsSection, x: Double) {
        p.y += 8
        p.pen.text(s.title, x, p.y + 9, 11, .semibold, p.ink.label, max: 249)
        p.y += 15
        p.table(
            [RptColumn(width: 110, right: false), RptColumn(width: 139)], [], s.lines.map { [$0.0, $0.1] },
            x: x, rowHeight: 13.5, bottom: min(RptPage.bottom, p.y + 200)
        )
    }
}

// MARK: - Settings PDF

enum RptSettingsPDF {
    static func write(_ sections: [RptSettingsSection], options: RptPdfOptions) -> URL? {
        let l = options.lang
        let rowHeight = 15.0
        // Split into columns of rows first, so the number of pages is known.
        var pages: [[RptSettingsSection]] = [[]]
        var used = 0.0
        let room = RptPage.bottom - 90 - (options.patient.isEmpty ? 0 : 12) - (options.insulinLine.isEmpty ? 0 : 12)
        for s in sections {
            var lines = s.lines
            var title = s.title
            while !lines.isEmpty {
                let free = Int((room - used - 26) / rowHeight)
                if free < 3 {
                    pages.append([])
                    used = 0
                    continue
                }
                let part = Array(lines.prefix(free))
                pages[pages.count - 1].append(RptSettingsSection(title: title, lines: part))
                used += Double(part.count) * rowHeight + 26
                lines = Array(lines.dropFirst(free))
                title = s.title + " (2)"
            }
        }
        let date = RptFmt.long(Date(), l) + " " + RptFmt.year(Date())
        var drawers: [RptReport.Drawer] = []
        for part in pages where !part.isEmpty {
            let first = drawers.isEmpty
            let draw: RptReport.Drawer = { p in
                p.header(l.t("Настройки на iAPS", "iAPS-Einstellungen", "iAPS settings"), date)
                if first { p.patientLine() }
                for s in part {
                    p.heading(s.title)
                    p.table(
                        [RptColumn(width: 300, right: false), RptColumn(width: 223)], [], s.lines.map { [$0.0, $0.1] },
                        rowHeight: rowHeight
                    )
                }
            }
            drawers.append(draw)
        }
        return RptPdfFile.write(drawers, options: options, name: "iAPS-\(l.t("nastroiki", "Einstellungen", "settings"))")
    }
}

// MARK: - File

enum RptPdfFile {
    static func write(_ pages: [RptReport.Drawer], options: RptPdfOptions, name: String) -> URL? {
        guard !pages.isEmpty else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name + ".pdf")
        let ink = options.economy ? RptInk.economy : RptInk.paper
        let l = options.lang
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842))
        do {
            try renderer.writePDF(to: url) { context in
                for (i, draw) in pages.enumerated() {
                    autoreleasepool {
                        context.beginPage()
                        let c = context.cgContext
                        c.saveGState()
                        c.translateBy(x: 36, y: 0)
                        let page = RptPage(RptPen(c), ink, options)
                        draw(page)
                        let owner = options.patient.isEmpty ? "" : options.patient + " · "
                        let insulin = options.insulinShort.isEmpty ? "" : " · " + options.insulinShort
                        page.pen.text(
                            "\(owner)iAPS · \(RptFmt.unit(options.mmol))\(insulin)", 0, 824, 7.5, .regular, ink.secondary, max: 430
                        )
                        page.pen.text(
                            "\(i + 1) " + l.t("от", "von", "of") + " \(pages.count)", page.w, 824, 7.5, .regular, ink.secondary, .right
                        )
                        c.restoreGState()
                    }
                }
            }
            return url
        } catch {
            return nil
        }
    }
}

// MARK: - Shared texts

enum RptText {
    static func realUnits(_ l: RptLang) -> String {
        l.t("U200, истински единици", "U200, echte Einheiten", "U200, real units")
    }

    static func realUnitsLine(_ l: RptLang) -> String {
        l.t(
            "Инсулин U200: истински единици. В iAPS дозите са наполовина, ISF и CR са двойни.",
            "Insulin U200: echte Einheiten. In iAPS stehen halbe Dosen, ISF und CR sind doppelt.",
            "Insulin U200: real units. iAPS itself holds half the doses and double ISF and CR."
        )
    }

    static func iapsUnits(_ l: RptLang) -> String {
        l.t("U200, числа от iAPS", "U200, Werte aus iAPS", "U200, values from iAPS")
    }

    static func iapsUnitsLine(_ l: RptLang) -> String {
        l.t(
            "Инсулин U200. Числата са както стоят в iAPS: 1 U в iAPS = 2 истински единици.",
            "Insulin U200. Werte genau wie in iAPS: 1 U in iAPS = 2 echte Einheiten.",
            "Insulin U200. The values are exactly those in iAPS: 1 U in iAPS = 2 real units."
        )
    }

    static func zoneNames(_ l: RptLang) -> [String] {
        [
            l.t("Много ниска", "Sehr niedrig", "Very low"), l.t("Ниска", "Niedrig", "Low"),
            l.t("В диапазон", "Im Bereich", "In range"), l.t("Висока", "Hoch", "High"),
            l.t("Много висока", "Sehr hoch", "Very high")
        ]
    }

    static func zoneRanges(_ mmol: Bool, _ l: RptLang) -> [String] {
        let below = l.t("под", "unter", "below")
        let above = l.t("над", "über", "above")
        if !mmol { return ["\(below) 54", "54 - 69", "70 - 180", "181 - 250", "\(above) 250"] }
        func n(_ v: Double) -> String { RptFmt.num(v, 1, l) }
        return [
            "\(below) " + n(3.0), n(3.0) + " - " + n(3.8), n(3.9) + " - " + n(10.0), n(10.1) + " - " + n(13.9), "\(above) " + n(13.9)
        ]
    }

    static func goal(_ g: RptGoals, _ l: RptLang) -> String {
        let a = RptFmt.num(g.minInRange, 0, l)
        let b = RptFmt.num(g.maxLow, 0, l)
        return l.t(
            "Цел: поне \(a)% в диапазон, най-много \(b)% ниска.",
            "Ziel: mindestens \(a)% im Bereich, höchstens \(b)% niedrig.",
            "Goal: at least \(a)% in range, at most \(b)% low."
        )
    }

    static func fpuAsCarbs(_ l: RptLang) -> String { l.t("FPU като ВХ", "FPE als KH", "FPU as carbs") }

    static func noData(_ l: RptLang) -> String {
        l.t("Няма данни за този период.", "Keine Daten für diesen Zeitraum.", "No data for this period.")
    }

    static func noMicros(_ l: RptLang) -> String {
        l.t(
            "За този период няма храна, записана с витамини и минерали.",
            "Für diesen Zeitraum gibt es kein Essen mit Vitamin- und Mineralstoffdaten.",
            "There is no food with vitamin and mineral data in this period."
        )
    }

    static func microsNote(_ l: RptLang) -> String {
        l.t(
            "Процентите са от препоръчителния дневен прием по EFSA. Смята се само храната, която е записана с хранителни данни.",
            "Die Prozente beziehen sich auf die empfohlene Tagesmenge nach EFSA. Gezählt wird nur Essen, das mit Nährstoffdaten erfasst ist.",
            "Percentages refer to the EFSA reference intake. Only food that was saved with nutrient data is counted."
        )
    }

    static func eventColor(_ k: RptEventKind, _ ink: RptInk) -> UIColor {
        switch k {
        case .reservoir: return ink.bolus
        case .site: return ink.basal
        case .battery: return ink.scoreText[2]
        case .occlusion: return ink.error
        case .connection: return ink.secondary
        case .suspend: return ink.zones[4]
        case .alarm: return ink.smb
        }
    }

    static func glossary(_ l: RptLang, mmol: Bool, factor: Double) -> [(String, String)] {
        let unit = RptFmt.unit(mmol)
        let f = RptFmt.num(factor, 1, l)
        return [
            ("ISF", l.t("с колко \(unit) пада глюкозата от 1 U инсулин", "um wie viel \(unit) 1 U Insulin die Glukose senkt", "how many \(unit) 1 U of insulin lowers glucose")),
            (l.fpu, l.t("мазнини и белтъчини: 1 FPU = 100 kcal. На немски FPE", "Fett und Eiweiß: 1 FPE = 100 kcal", "fat and protein: 1 FPU = 100 kcal")),
            (fpuAsCarbs(l), l.t("колко грама въглехидрати смята iAPS за тях (фактор \(f))", "so viele Gramm Kohlenhydrate rechnet iAPS dafür (Faktor \(f))", "how many grams of carbs iAPS counts for them (factor \(f))")),
            ("CR", l.t("за колко грама въглехидрати стига 1 U", "wie viele Gramm Kohlenhydrate 1 U abdeckt", "how many grams of carbs 1 U covers")),
            ("Ratio", l.t("над 1 алгоритъмът дава повече инсулин, под 1 по-малко", "über 1 gibt der Algorithmus mehr Insulin, unter 1 weniger", "above 1 the algorithm gives more insulin, below 1 less")),
            (l.t("Цел", "Ziel", "Target"), l.t("глюкозата, към която алгоритъмът се стреми", "Glukosewert, den der Algorithmus anstrebt", "the glucose the algorithm is aiming for")),
            ("Override", l.t("временна промяна на профила, например 70% инсулин при спорт", "vorübergehende Profiländerung, z. B. 70% Insulin beim Sport", "temporary change of the profile, for example 70% insulin for sport")),
            (l.t("Временна цел", "Temporäres Ziel", "Temp target"), l.t("друга цел за глюкозата за определено време", "anderer Zielwert für eine bestimmte Zeit", "another glucose target for a limited time")),
            ("SMB", l.t("малък болус, който алгоритъмът подава сам", "kleiner Bolus, den der Algorithmus selbst abgibt", "small bolus the algorithm delivers on its own")),
            ("TBR", l.t("временен базал, който замества зададения", "temporäre Basalrate statt der eingestellten", "temporary basal rate that replaces the scheduled one")),
            ("GMI", l.t("оценка на HbA1c по сензора", "Schätzung des HbA1c aus Sensorwerten", "estimate of HbA1c from sensor data")),
            ("CV", l.t("колко се люлее глюкозата спрямо средната", "wie stark die Glukose um den Mittelwert schwankt", "how much glucose swings around the average"))
        ]
    }
}

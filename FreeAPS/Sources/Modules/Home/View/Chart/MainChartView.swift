import Algorithms
import Combine
import SwiftDate
import SwiftUI

enum PredictionType: Hashable {
    case iob
    case cob
    case zt
    case uam
}

struct DotInfo {
    let rect: CGRect
    let value: Decimal
    let text: String?
    let textRect: CGRect?
}

/// One bolus along the curve
struct InsulinMark {
    let rect: CGRect
    let isSMB: Bool
    let amount: Decimal
    var text: String?
    var textRect: CGRect?
}

struct AnnouncementDot {
    let rect: CGRect
    let value: Decimal
    let note: String
}

struct OverrideStruct {
    let start: Date
    let end: Date
    let glucose: Int
}

typealias GlucoseYRange = (minValue: Int, minY: CGFloat, maxValue: Int, maxY: CGFloat)

struct GlucosePeak {
    let xStart: CGFloat
    let yStart: CGFloat
    let glucose: Int
    let text: String
    let textRect: CGRect
    let type: ExtremumType
}

enum ChartConfig {
    static let endID = "End"
    static let basalHeight: CGFloat = 28 // hangs from the top
    static let topYPadding: CGFloat = 64 // the basal and the boluses above a high glucose
    static let bottomPadding: CGFloat = 20 // the hours
    static let activityChartHeight: CGFloat = 42 // active insulin and carbs
    static let glucoseGap: CGFloat = 28 // room for the carbs under the curve
    static let mainChartBottomPadding: CGFloat = bottomPadding + glucoseGap
    static let mainChartBottomPaddingWithActivity: CGFloat = mainChartBottomPadding + activityChartHeight
    static let insulinOffset: CGFloat = 12
    static let bolusHeight: CGFloat = 28
    static let labelWidth: CGFloat = 32
    static let cobChartHeight: CGFloat = activityChartHeight
    static let minAdditionalWidth: CGFloat = 150
    static let maxGlucose = 270
    static let minGlucose = 40
    static let yLinesCount = 5
    static let bolusSize: CGFloat = 8
    static let bolusScale: CGFloat = 2.5
    static let carbsSize: CGFloat = 6
    static let maxCarbSize: CGFloat = 45
    static let fpuSize: CGFloat = 4
    static let carbsScale: CGFloat = 0.3
    static let fpuScale: CGFloat = 0.5
    static let announcementSize: CGFloat = 8
    static let announcementScale: CGFloat = 2.5
    static let owlSeize: CGFloat = 20
    static let glucoseSize: CGFloat = 4
    static let owlOffset: CGFloat = 40
    static let carbOffset: CGFloat = 13
    static let pointSizeHeight: Double = 5
    static let pointSizeHeightCarbs: Double = 5
    static let carbHeight: Decimal = 45
    static let carbWidth: CGFloat = 5
    static let peakHorizontalPadding: CGFloat = 4
    static let peakVerticalPadding: CGFloat = 2
    static let peakMargin: CGFloat = 6
    static let peakCornerRadius: CGFloat = 2
    static let insulinCarbLabelMargin: CGFloat = 2
}

struct MainChartView: View {
    @State var data: ChartModel
    @Binding var triggerUpdate: Bool

    @State private var geom: CalculatedGeometries? = nil

    private let calculationQueue = DispatchQueue(label: "MainChartView.calculationQueue")

    @State private var latestSize: CGSize = .zero
    @State private var updatesCancellable: AnyCancellable?

    @State private var sizeChanges = PassthroughSubject<Void, Never>()
    @State private var updateRequests = PassthroughSubject<Void, Never>()
    @Environment(\.scenePhase) private var scenePhase

    @State private var shouldScrollAfterUpdate = true
    @State private var scrollTrigger = 0

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let geom = self.geom {
                    MainChartCanvas(geom: geom, data: data, scrollTrigger: $scrollTrigger)
                }
            }
            .clipped()
            .onAppear {
                latestSize = geo.size
                subscribeToUpdates()
                sizeChanges.send(())
            }
            .onChange(of: geo.size) {
                latestSize = geo.size
                sizeChanges.send(())
            }
            .onChange(of: triggerUpdate) {
                updateRequests.send(())
            }
            .onChange(of: data.screenHours) {
                shouldScrollAfterUpdate = true
            }
            .onChange(of: scenePhase) {
                switch scenePhase {
                case .active:
                    subscribeToUpdates()
                    updateRequests.send(())
                case .background,
                     .inactive:
                    unsubscribeFromUpdates()
                @unknown default:
                    print("unknown scene phase: \(scenePhase)")
                }
            }
        }
    }

    private func triggerScroll() {
        scrollTrigger &+= 1
    }

    private func update(fullSize: CGSize) {
        let started = Date.now

        // the labels of the glucose axis are beside the chart
        let chartSize = CGSize(width: max(fullSize.width - ChartConfig.labelWidth, 1), height: fullSize.height)
        let geom = CalculatedGeometries.make(fullSize: chartSize, data: data)

        let ended = Date.now
        debug(
            .service,
            "main chart update: \(ended.timeIntervalSince(started) * 1000) milliseconds"
        )

        DispatchQueue.main.async {
            if self.shouldScrollAfterUpdate {
                triggerScroll()
                self.shouldScrollAfterUpdate = false
            }
            self.geom = geom
        }
    }

    private func ping<T: Equatable>(_ p: Published<T>.Publisher) -> AnyPublisher<Void, Never> {
        p.removeDuplicates()
            .map { _ in () }
            .eraseToAnyPublisher()
    }

    private func subscribeToUpdates() {
        guard updatesCancellable == nil else { return }
        let debouncedPublishers: [AnyPublisher<Void, Never>] = [
            ping(data.$screenHours),
            ping(data.$showInsulinActivity),
            ping(data.$showCobChart),
            ping(data.$useInsulinBars),
            ping(data.$useCarbBars),
            ping(data.$tempBasals),
            ping(data.$suspensions),
            ping(data.$maxBasal),
            ping(data.$autotunedBasalProfile),
            ping(data.$glucose),
            ping(data.$activity),
            ping(data.$cob),
            ping(data.$isManual),
            ping(data.$announcement),
            ping(data.$boluses),
            ping(data.$carbs),
            ping(data.$tempTargets),
            ping(data.$suggestion),
            ping(data.$latestOverride),
            ping(data.$overrideHistory),
            ping(data.$lowGlucose),
            ping(data.$highGlucose),
            ping(data.$units),
            ping(data.$minimumSMB),
            ping(data.$chartGlucosePeaks),
            ping(data.$yGridLabels),
            ping(data.$thresholdLines),
            ping(data.$displayYgridLines),
            ping(data.$inRangeAreaFill),
            ping(data.$hidePredictions)
        ]

        let immediatePublishers: [AnyPublisher<Void, Never>] = [
            sizeChanges.eraseToAnyPublisher(),
            updateRequests.eraseToAnyPublisher()
        ]

        let debouncedUpdates: AnyPublisher<Void, Never> =
            Publishers.MergeMany(debouncedPublishers)
                .debounce(for: .milliseconds(15), scheduler: calculationQueue)
                .eraseToAnyPublisher()

        let immediateUpdates: AnyPublisher<Void, Never> =
            Publishers.MergeMany(immediatePublishers)
                .eraseToAnyPublisher()

        updatesCancellable =
            Publishers.MergeMany([debouncedUpdates, immediateUpdates])
                .receive(on: calculationQueue)
                .sink { _ in
                    update(fullSize: latestSize)
                }
    }

    private func unsubscribeFromUpdates() {
        updatesCancellable?.cancel()
        updatesCancellable = nil
    }
}

struct MainChartCanvas: View {
    let geom: CalculatedGeometries
    let data: ChartModel
    @Binding var scrollTrigger: Int

    @Environment(\.colorScheme) var colorScheme
    @Environment(\.appPalette) private var palette

    private var theme: AppTheme { AppTheme(palette, colorScheme) }

    private enum Command {
        static let open = "🔴"
        static let closed = "🟢"
        static let suspend = "❌"
        static let resume = "✅"
        static let tempbasal = "basal"
        static let bolus = "💧"
        static let meal = "🍴"
        static let override = "👤"
    }

    private let date24Formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.setLocalizedDateFormatFromTemplate("HH")
        return formatter
    }()

    private let glucoseFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 1
        return formatter
    }()

    var body: some View {
        ZStack(alignment: .topLeading) {
            yGridView
                .frame(width: geom.fullSize.width)
            mainScrollView
                .frame(width: geom.fullSize.width)
            panelTitles
            if data.yGridLabels {
                glucoseLabelsView
            }
            if data.showInsulinActivity, data.insulinActivityLabels {
                activityLabelsView
            }
        }
    }

    /// The names stay in place while the chart is moved.
    private var panelTitles: some View {
        ZStack(alignment: .topLeading) {
            // Beside the chart, so it never lies on the basal
            Text("Basal")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(theme.insulinText)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(width: ChartConfig.labelWidth)
                .offset(x: geom.fullSize.width + 1, y: 2)

            if data.showInsulinActivity || data.showCobChart {
                Text("Active")
                    .foregroundStyle(theme.secondary)
                    .offset(x: 6, y: geom.activePanelTop + 3)
            }
        }
        .font(.system(size: 10.5, weight: .semibold))
        .allowsHitTesting(false)
    }

    private var mainScrollView: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            ScrollViewReader { scroll in
                ZStack(alignment: .top) {
                    tempTargetsView.drawingGroup()
                    overridesView.drawingGroup()
                    basalView
                    mainView.id(ChartConfig.endID)
                        .drawingGroup()
                        /* .onChange(of: data.glucose) { _ in
                             scroll.scrollTo(ChartConfig.endID, anchor: .trailing)
                         }
                         .onChange(of: data.suggestion) { _ in
                             scroll.scrollTo(ChartConfig.endID, anchor: .trailing)
                         }
                         .onChange(of: data.tempBasals) { _ in
                             scroll.scrollTo(ChartConfig.endID, anchor: .trailing)
                         } */
                        .onChange(of: scrollTrigger) {
                            DispatchQueue.main.async {
                                scroll.scrollTo(ChartConfig.endID, anchor: startPoint)
                            }
                        }
                }
            }
        }
        .defaultScrollAnchor(startPoint)
    }

    /// Where the chart stands before it is moved. With 2 hours "now" is in the middle: the past is to the left
    /// and the forecast to the right, and both can be scrolled. With more hours it stands at the end, as before.
    private var startPoint: UnitPoint {
        let screen = geom.fullSize.width
        let canScroll = geom.fullGlucoseWidth + geom.additionalWidth - screen
        let forecastOutside = geom.additionalWidth - screen / 2
        guard geom.showsTwoHours, canScroll > 0, forecastOutside > 0 else { return .trailing }
        // The point is measured in the part which can be scrolled
        return UnitPoint(x: 1 - forecastOutside / canScroll, y: 0.5)
    }

    private var yGridView: some View {
        let useColour = data.displayYgridLines ? Color.secondary : Color.clear
        return ZStack {
            if data.displayYgridLines {
                Path { path in
                    for (line, _) in geom.horizontalGrid {
                        path.move(to: CGPoint(x: 0, y: line))
                        path.addLine(to: CGPoint(x: geom.fullSize.width, y: line))
                    }
                }.stroke(useColour, lineWidth: 0.15)
            }

            // in-range highlight
            if data.inRangeAreaFill,
               let (highLineY, _) = geom.highThresholdLine,
               let (lowLineY, _) = geom.lowThresholdLine
            {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(theme.inRange.opacity(theme.dark ? 0.2 : 0.15))
                    .frame(width: geom.fullSize.width, height: max(lowLineY - highLineY, 0))
                    .position(x: geom.fullSize.width / 2, y: (highLineY + lowLineY) / 2)
            }

            // horizontal limits
            if data.thresholdLines {
                if let (highLineY, _) = geom.highThresholdLine {
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: highLineY))
                        path.addLine(to: CGPoint(x: geom.fullSize.width, y: highLineY))
                    }.stroke(Color.loopYellow, lineWidth: 0.4).opacity(0.8)
                }
                if let (lowLineY, _) = geom.lowThresholdLine {
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: lowLineY))
                        path.addLine(to: CGPoint(x: geom.fullSize.width, y: lowLineY))
                    }.stroke(Color.loopRed, lineWidth: 0.4).opacity(0.8)
                }
            }

            if data.showInsulinActivity || data.showCobChart, data.secondaryChartBackdrop {
                panelGround(
                    top: geom.activePanelTop,
                    height: ChartConfig.activityChartHeight
                )
            }

            if data.showInsulinActivity, data.insulinActivityGridLines {
                ForEach([(geom.peakActivity_1unit_y, 1), (geom.peakActivity_maxBolus_y, 2)], id: \.1) { yCoord, _ in
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: yCoord))
                        path.addLine(to: CGPoint(x: geom.fullSize.width, y: yCoord))
                    }.stroke(Color.secondary, lineWidth: 0.15)
                }
            }

            // thicker zero guideline for activity/COB
            if data.showInsulinActivity, data.insulinActivityGridLines, let yCoord = geom.activityZeroPointY {
                Path { path in
                    path.move(to: CGPoint(x: 0, y: yCoord))
                    path.addLine(to: CGPoint(x: geom.fullSize.width, y: yCoord))
                }.stroke(Color.secondary, lineWidth: 0.4)
            }
        }
    }

    private func panelGround(top: CGFloat, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color.white.opacity(theme.dark ? 0.07 : 0.5))
            .frame(width: geom.fullSize.width, height: height)
            .position(x: geom.fullSize.width / 2, y: top + height / 2)
    }

    private var glucoseLabelsView: some View {
        ForEach(geom.glucoseLabels, id: \.1) { (lineY, glucose) -> AnyView in
            let value = Double(glucose) *
                (data.units == .mmolL ? Double(GlucoseUnits.exchangeRate) : 1)

            Text(value == 0 ? "" : glucoseFormatter.string(from: value as NSNumber) ?? "")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(theme.secondary)
                .position(CGPoint(x: geom.fullSize.width + ChartConfig.labelWidth / 2 + 2, y: lineY))
                .asAny()
        }
    }

    private var activityLabelsView: some View {
        ForEach(
            [
                (Decimal(1.0), geom.peakActivity_1unit, geom.peakActivity_1unit_y, 1),
                (data.maxBolus, geom.peakActivity_maxBolus, geom.peakActivity_maxBolus_y, 2)
            ],
            id: \.2
        ) { bolus, _, yCoord, _ in
            let value = bolus

            return HStack(spacing: 2) {
                Text(glucoseFormatter.string(from: value as NSNumber) ?? "").font(.bolusDotFont)
                Text("U").font(.bolusDotFont.smallCaps()) // .foregroundStyle(Color.secondary)
            }.foregroundStyle(theme.insulinText.opacity(0.8))
                .position(CGPoint(x: geom.fullSize.width + ChartConfig.labelWidth / 2 + 2, y: yCoord))
                .asAny()
        }
    }

    private var basalView: some View {
        ZStack {
            geom.tempBasalPath.fill(theme.insulin.opacity(0.35))
            geom.regularBasalPath.stroke(theme.insulin, style: StrokeStyle(lineWidth: 0.7, dash: [4]))
            geom.suspensionsPath.stroke(Color.loopGray.opacity(0.7), style: StrokeStyle(lineWidth: 0.7)).scaleEffect(x: 1, y: -1)
            geom.suspensionsPath.fill(Color.loopGray.opacity(0.2)).scaleEffect(x: 1, y: -1)
        }
        .frame(
            width: geom.fullGlucoseWidth + geom.additionalWidth,
            height: ChartConfig.basalHeight
        )
        // hangs from the top
        .scaleEffect(x: 1, y: -1)
        .drawingGroup()
    }

    private var mainView: some View {
        Group {
            VStack {
                ZStack {
                    xGridView
                    bolusView
                    if data.smooth { unSmoothedGlucoseView }
                    else { connectingGlucoseLinesView }
                    glucoseCurve
                    if data.chartGlucosePeaks {
                        glucosePeaksView
                    }
                    if data.showInsulinActivity {
                        activityView
                    }
                    if data.showCobChart {
                        cobView
                    }
                    carbsView // has to be after activityView()
                    manualGlucoseView
                    manualGlucoseCenterView
                    announcementView
                    if !data.hidePredictions {
                        predictionsView
                    }
                    if data.fpus { fpuView }
                }
                timeLabelsView
            }
        }
        .frame(
            width: geom.fullGlucoseWidth + geom.additionalWidth
        )
    }

    private var xGridView: some View {
        let useColour = data.displayXgridLines ? Color.secondary : Color.clear
        return ZStack {
            Path { path in
                for hour in 0 ..< data.hours + data.hours {
                    if data.screenHours < 12 || hour % 2 == 0 {
                        // only show every second line if screenHours is too big
                        let x = geom.firstHourPosition +
                            geom.oneSecondWidth *
                            CGFloat(hour) * CGFloat(1.hours.timeInterval)
                        path.move(to: CGPoint(x: x, y: 0))
                        path.addLine(to: CGPoint(x: x, y: geom.fullSize.height - 20))
                    }
                }
            }
            .stroke(useColour, lineWidth: 0.15)

            Path { path in // vertical timeline
                path.move(to: CGPoint(x: geom.currentTimeX, y: 0))
                path.addLine(to: CGPoint(x: geom.currentTimeX, y: geom.fullSize.height - 20))
            }
            .stroke(
                colorScheme == .dark ? IAPSconfig.chartBackgroundLight : IAPSconfig.chartBackgroundDark,
                style: StrokeStyle(lineWidth: 0.5, dash: [5])
            )
        }
    }

    private var timeLabelsView: some View {
        let format = date24Formatter
        return ZStack {
            ForEach(0 ..< data.hours + data.hours, id: \.hours) { hour in
                if data.screenHours >= 12 && hour % 2 == 1 {
                    // only show every second time label if screenHours is too big
                    EmptyView()
                } else {
                    Text(format.string(from: geom.firstHourDate.addingTimeInterval(hour.hours.timeInterval)))
                        .font(.chartTimeFont)
                        .position(
                            x: geom.firstHourPosition +
                                geom.oneSecondWidth *
                                CGFloat(hour) * CGFloat(1.hours.timeInterval),
                            y: 10.0
                        )
                        .foregroundColor(.secondary)
                }
            }
        }.frame(maxHeight: 20)
    }

    private var curveWidth: CGFloat {
        data.screenHours >= 24 ? 2 : data.screenHours >= 12 ? 2.5 : 3
    }

    /// The curve in the colour of its glucose: red below, green inside, orange above the limits.
    private var glucoseCurve: some View {
        ZStack {
            ForEach(0 ..< 3, id: \.self) { kind in
                let color = kind == 0 ? theme.low : kind == 1 ? theme.inRange : theme.high
                curvePath(kind).stroke(color, style: StrokeStyle(lineWidth: curveWidth, lineCap: .round))
                lonelyDots(kind).fill(color)
            }
            if let last = geom.glucoseDots.last, let glucose = last.glucose {
                let kind = glucoseKind(Decimal(glucose))
                Circle().fill(Color.white).frame(width: 12, height: 12)
                    .overlay {
                        Circle()
                            .fill(kind == 0 ? theme.low : kind == 1 ? theme.inRange : theme.high)
                            .frame(width: 8.8, height: 8.8)
                    }
                    .shadow(color: .black.opacity(0.2), radius: 1)
                    .position(x: last.rect.midX, y: last.rect.midY)
            }
        }
    }

    private func glucoseKind(_ glucose: Decimal) -> Int {
        glucose <= data.lowGlucose ? 0 : glucose < data.highGlucose ? 1 : 2
    }

    /// Readings further apart than this are not joined, a gap has to be seen.
    private var longestGap: CGFloat { geom.oneSecondWidth * 16 * 60 }

    private func curvePath(_ kind: Int) -> Path {
        Path { path in
            let dots = geom.glucoseDots
            guard dots.count > 1 else { return }
            for index in 1 ..< dots.count {
                guard let before = dots[index - 1].glucose, let after = dots[index].glucose,
                      dots[index].rect.midX - dots[index - 1].rect.midX < longestGap,
                      glucoseKind(Decimal(before + after) / 2) == kind
                else { continue }
                path.move(to: CGPoint(x: dots[index - 1].rect.midX, y: dots[index - 1].rect.midY))
                path.addLine(to: CGPoint(x: dots[index].rect.midX, y: dots[index].rect.midY))
            }
        }
    }

    /// A reading without a neighbour would not be drawn by the curve.
    private func lonelyDots(_ kind: Int) -> Path {
        Path { path in
            let dots = geom.glucoseDots
            for index in dots.indices {
                guard let glucose = dots[index].glucose, glucoseKind(Decimal(glucose)) == kind else { continue }
                let near = (index > 0 && dots[index].rect.midX - dots[index - 1].rect.midX < longestGap) ||
                    (index + 1 < dots.count && dots[index + 1].rect.midX - dots[index].rect.midX < longestGap)
                if !near { path.addEllipse(in: dots[index].rect) }
            }
        }
    }

    private var glucosePeaksView: some View {
        ForEach(geom.glucosePeaks, id: \.xStart) { peak in
            let kind = glucoseKind(Decimal(peak.glucose))
            Text(peak.text)
                .font(geom.peaksFont)
                .fontWeight(.bold)
                .foregroundStyle(kind == 0 ? theme.lowText : kind == 1 ? theme.inRangeText : theme.highText)
                .fixedSize()
                .position(CGPoint(x: peak.textRect.midX, y: peak.textRect.midY))
        }
    }

    private var activityView: some View {
        ZStack {
            positiveActivityFillPath()
                .fill(theme.insulin.opacity(0.5))

            negativeActivityFillPath()
                .fill(theme.low.opacity(0.5))

            activityStrokePath()
                .stroke(
                    colorScheme == .dark ? Color.white.opacity(0.3) : Color.black.opacity(0.5),
                    style: StrokeStyle(lineWidth: 0.5)
                )
        }
    }

    private func positiveActivityFillPath() -> Path {
        Path { path in
            guard geom.activityDots.count >= 2 else { return }
            guard let zeroY = geom.activityZeroPointY else { return }

            var hasPositiveValues = false

            for i in 0 ..< geom.activityDots.count {
                let point = geom.activityDots[i]

                if point.y < zeroY {
                    if !hasPositiveValues {
                        // Start a new positive section
                        path.move(to: CGPoint(x: point.x, y: zeroY))
                        hasPositiveValues = true
                    }
                    path.addLine(to: point)
                } else if hasPositiveValues {
                    // End the positive section
                    path.addLine(to: CGPoint(x: point.x, y: zeroY))
                    path.closeSubpath()
                    hasPositiveValues = false
                }
            }

            // Close final positive section if needed
            if hasPositiveValues {
                let lastPoint = geom.activityDots.last!
                path.addLine(to: CGPoint(x: lastPoint.x, y: zeroY))
                path.closeSubpath()
            }
        }
    }

    private func negativeActivityFillPath() -> Path {
        Path { path in
            guard geom.activityDots.count >= 2 else { return }
            guard let zeroY = geom.activityZeroPointY else { return }

            var hasNegativeValues = false

            for i in 0 ..< geom.activityDots.count {
                let point = geom.activityDots[i]

                if point.y > zeroY {
                    if !hasNegativeValues {
                        // Start a new negative section
                        path.move(to: CGPoint(x: point.x, y: zeroY))
                        hasNegativeValues = true
                    }
                    path.addLine(to: point)
                } else if hasNegativeValues {
                    // End the negative section
                    path.addLine(to: CGPoint(x: point.x, y: zeroY))
                    path.closeSubpath()
                    hasNegativeValues = false
                }
            }

            // Close final negative section if needed
            if hasNegativeValues {
                let lastPoint = geom.activityDots.last!
                path.addLine(to: CGPoint(x: lastPoint.x, y: zeroY))
                path.closeSubpath()
            }
        }
    }

    private func activityStrokePath() -> Path {
        Path { path in
            guard geom.activityDots.count >= 2 else { return }
            path.move(to: geom.activityDots[0])
            for point in geom.activityDots.dropFirst() {
                path.addLine(to: point)
            }
        }
    }

    private var cobView: some View {
        ZStack {
            cobStrokePath(closed: true)
                .fill(theme.carbs.opacity(0.45))
            cobStrokePath(closed: false)
                .stroke(
                    colorScheme == .light ? Color.brown : Color.loopYellow,
                    style: StrokeStyle(lineWidth: 0.5, lineCap: .round)
                )
        }
    }

    private func cobStrokePath(closed: Bool) -> Path {
        Path { path in
            guard let cobZeroPointY = geom.cobZeroPointY else { return }
            var isDrawing = false

            for (point, cob) in geom.cobDots.reversed() {
                if cob.cob > 0 {
                    if !isDrawing {
                        if closed {
                            path.move(to: CGPoint(x: point.x, y: cobZeroPointY))
                            path.addLine(to: point)
                        } else {
                            path.move(to: point)
                        }
                        isDrawing = true
                    } else {
                        path.addLine(to: point)
                    }
                } else {
                    if isDrawing {
                        path.addLine(to: point)
                        isDrawing = false
                    }
                }
            }

            if closed {
                if isDrawing, let (latest, _) = geom.cobDots.first {
                    path.addLine(to: CGPoint(x: latest.x, y: cobZeroPointY))
                }
            }
        }
    }

    private var connectingGlucoseLinesView: some View {
        Path { path in
            var lines: [CGPoint] = []
            for rect in geom.glucoseDots {
                lines.append(CGPoint(x: rect.rect.midX, y: rect.rect.midY))
            }
            path.addLines(lines)
        }
        .stroke(Color.primary, lineWidth: 0.25)
    }

    private var manualGlucoseView: some View {
        Path { path in
            for rect in geom.manualGlucoseDots {
                path.addEllipse(in: rect)
            }
        }
        .fill(Color.gray)
    }

    private var announcementView: some View {
        ZStack {
            ForEach(geom.announcementDots, id: \.rect.minX) { info -> AnyView in
                let position = CGPoint(x: info.rect.midX, y: info.rect.maxY - ChartConfig.owlOffset)
                let command = info.note.lowercased()
                let type: String =
                    command.contains("true") ?
                    Command.closed :
                    command.contains("false") ?
                    Command.open :
                    command.contains("suspend") ?
                    Command.suspend :
                    command.contains("resume") ?
                    Command.resume :
                    command.contains("tempbasal") ?
                    Command.tempbasal :
                    command.contains("override") ?
                    Command.override :
                    command.contains("meal") ?
                    Command.meal :
                    command.contains("bolus") ?
                    Command.bolus : ""

                Text(type).font(.announcementSymbolFont).foregroundStyle(.orange)
                    .offset(x: 0, y: -15)
                    .position(position).asAny()
            }
        }
    }

    private var manualGlucoseCenterView: some View {
        Path { path in
            for rect in geom.manualGlucoseDotsCenter {
                path.addEllipse(in: rect)
            }
        }
        .fill(Color.red)
    }

    private var unSmoothedGlucoseView: some View {
        Path { path in
            var lines: [CGPoint] = []
            for rect in geom.unSmoothedGlucoseDots {
                lines.append(CGPoint(x: rect.midX, y: rect.midY))
                path.addEllipse(in: rect)
            }
            path.addLines(lines)
        }
        .stroke(Color.secondary, lineWidth: 0.5)
    }

    /// SMBs are violet, the boluses given by hand are blue
    private var bolusView: some View {
        ZStack {
            insulinPath(smb: false).fill(theme.insulin)
            insulinPath(smb: false).stroke(theme.label.opacity(0.5), lineWidth: 0.3)
            insulinPath(smb: true).fill(theme.profile)
            insulinPath(smb: true).stroke(theme.label.opacity(0.5), lineWidth: 0.3)

            ForEach(geom.insulinMarks.indices, id: \.self) { index in
                let mark = geom.insulinMarks[index]
                if let text = mark.text, let textRect = mark.textRect {
                    Text(text)
                        .font(geom.bolusFont)
                        .fontWeight(mark.isSMB ? .regular : .bold)
                        .foregroundStyle(mark.isSMB ? theme.profileText : theme.insulinText)
                        .fixedSize()
                        .rotationEffect(.degrees(mark.isSMB && data.useInsulinBars ? -90 : 0))
                        .position(x: textRect.midX, y: textRect.midY)
                }
            }
        }
    }

    private func insulinPath(smb: Bool) -> Path {
        Path { path in
            for mark in geom.insulinMarks where mark.isSMB == smb {
                let rect = mark.rect
                if data.useInsulinBars {
                    path.move(to: CGPoint(x: rect.midX, y: rect.maxY + ChartConfig.pointSizeHeight))
                    path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
                    path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
                    path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
                    path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                    path.closeSubpath()
                } else {
                    path.addEllipse(in: rect)
                }
            }
        }
    }

    private var carbsView: some View {
        ZStack {
            let carbsPath = geom.carbsPath
            carbsPath.fill(theme.carbs)

            if data.useCarbBars {
                ForEach(geom.carbsDots, id: \.rect.minX) { info in
                    if let string = info.text, let textRect = info.textRect {
                        Text(string)
                            .rotationEffect(Angle(degrees: -90))
                            .font(geom.bolusFont)
                            .position(
                                CGPoint(x: textRect.midX, y: textRect.midY)
                            )
                    }
                }
            } else {
                ForEach(geom.carbsDots, id: \.rect.minX) { info in
                    if let string = info.text, let textRect = info.textRect {
                        Text(string)
                            .font(geom.bolusFont)
                            .fontWeight(.bold)
                            .foregroundStyle(.white)
                            .position(
                                CGPoint(x: textRect.midX, y: textRect.midY)
                            )
                    }
                }
            }
        }
    }

    private var fpuView: some View {
        ZStack {
            let fpuPath = geom.fpuPath
            fpuPath.fill(data.useCarbBars ? .clear : theme.carbs)
            fpuPath.stroke(data.useCarbBars ? theme.carbs : Color.primary, lineWidth: data.useCarbBars ? 1.5 : 0.3)

            if data.useCarbBars, data.fpuAmounts {
                ForEach(geom.fpuDots, id: \.rect.minX) { info in
                    if let string = info.text, let textRect = info.textRect {
                        let position = textRect.origin
                        Text(string)
                            .rotationEffect(Angle(degrees: -90))
                            .font(geom.bolusFont)
                            .position(position)
                    }
                }
            } else if data.fpuAmounts {
                ForEach(geom.fpuDots, id: \.rect.minX) { info in
                    if let string = info.text, let textRect = info.textRect {
                        let position = textRect.origin
                        Text(string)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .position(position)
                    }
                }
            }
        }
    }

    private var tempTargetsView: some View {
        ZStack {
            geom.tempTargetsPath
                .fill(Color.tempBasal.opacity(0.5))
            geom.tempTargetsPath
                .stroke(Color.basal.opacity(0.5), lineWidth: 1)
        }
    }

    private var overridesView: some View {
        ZStack {
            geom.overridesPath
                .fill(Color.violet.opacity(colorScheme == .light ? 0.3 : 0.6))
            geom.overridesPath
                .stroke(Color.violet.opacity(0.7), lineWidth: 1)
        }
    }

    private var predictionsView: some View {
        Group {
            Path { path in
                for rect in geom.predictionDotsIOB {
                    path.addEllipse(in: rect)
                }
            }.fill(theme.insulin)

            Path { path in
                for rect in geom.predictionDotsCOB {
                    path.addEllipse(in: rect)
                }
            }.fill(theme.carbs)

            Path { path in
                for rect in geom.predictionDotsZT {
                    path.addEllipse(in: rect)
                }
            }.fill(theme.zt)

            Path { path in
                for rect in geom.predictionDotsUAM {
                    path.addEllipse(in: rect)
                }
            }.fill(theme.uam)
        }
    }
}

/// The names of the predictions, under the chart
struct ChartLegend: View {
    @ObservedObject var data: ChartModel

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    var body: some View {
        if !data.hidePredictions, data.showPredictionsLegend {
            let theme = AppTheme(palette, colorScheme)
            HStack(spacing: 24) {
                entry("IOB", theme.insulin, theme)
                entry("ZT", theme.zt, theme)
                entry("COB", theme.carbs, theme)
                entry("UAM", theme.uam, theme)
                Spacer(minLength: 0)
            }
        }
    }

    private func entry(_ name: String, _ color: Color, _ theme: AppTheme) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(verbatim: name).font(.system(size: 12, weight: .semibold)).foregroundStyle(theme.secondary)
        }
    }
}

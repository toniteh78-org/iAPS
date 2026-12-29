import ClockKit
import SwiftUI
import WatchKit

class ComplicationController: NSObject, CLKComplicationDataSource {
    // MARK: - Complication Configuration

    func getComplicationDescriptors(handler: @escaping ([CLKComplicationDescriptor]) -> Void) {
        let descriptors = [
            CLKComplicationDescriptor(
                identifier: "complication",
                displayName: "iAPS",
                supportedFamilies: [
                    .graphicRectangular,
                    .graphicCorner,
                    .graphicCircular,
                    .modularSmall,
                    .utilitarianSmall,
                    .circularSmall
                ]
            )
        ]

        // Call the handler with the currently supported complication descriptors
        handler(descriptors)
    }

    func handleSharedComplicationDescriptors(_: [CLKComplicationDescriptor]) {
        // Do any necessary work to support these newly shared complication descriptors
    }

    // MARK: - Timeline Configuration

    /// How long the last reading is drawn ahead, with its growing age
    private static let length: TimeInterval = 3 * 60 * 60

    func getTimelineEndDate(for complication: CLKComplication, withHandler handler: @escaping (Date?) -> Void) {
        handler(complication.family == .graphicRectangular ? Date().addingTimeInterval(Self.length) : nil)
    }

    func getPrivacyBehavior(for _: CLKComplication, withHandler handler: @escaping (CLKComplicationPrivacyBehavior) -> Void) {
        // Call the handler with your desired behavior when the device is locked
        handler(.showOnLockScreen)
    }

    /// The round picture which opens iAPS, in the size of this watch: 40, 41, 44 mm and the larger ones
    private func quickIcon(_ sizes: [CGFloat]) -> UIImage? {
        guard let picture = UIImage(named: "Prognoza") else { return nil }
        let device = WKInterfaceDevice.current()
        let width = device.screenBounds.width
        let side = sizes[width < 170 ? 0 : width < 180 ? 1 : width < 190 ? 2 : 3]
        let size = CGSize(width: side, height: side)
        UIGraphicsBeginImageContextWithOptions(size, false, device.screenScale)
        defer { UIGraphicsEndImageContext() }
        picture.draw(in: CGRect(origin: .zero, size: size))
        return UIGraphicsGetImageFromCurrentImageContext() ?? picture
    }

    // MARK: - Timeline Population

    private func faceEntry(_ state: WatchState?, _ date: Date) -> CLKComplicationTimelineEntry {
        CLKComplicationTimelineEntry(
            date: date,
            complicationTemplate: CLKComplicationTemplateGraphicRectangularFullView(GlucoseFace(state: state, date: date))
        )
    }

    func getCurrentTimelineEntry(
        for complication: CLKComplication,
        withHandler handler: @escaping (CLKComplicationTimelineEntry?) -> Void
    ) {
        switch complication.family {
        case .graphicRectangular:
            handler(faceEntry(WatchStateModel.savedState(), Date()))
        case .graphicCorner:
            guard let image = quickIcon([20, 21, 22, 24]) else {
                handler(nil)
                return
            }
            let template = CLKComplicationTemplateGraphicCornerTextImage(
                textProvider: CLKTextProvider(format: "%@", "iAPS"),
                imageProvider: CLKFullColorImageProvider(fullColorImage: image)
            )
            let timelineEntry = CLKComplicationTimelineEntry(date: Date(), complicationTemplate: template)
            handler(timelineEntry)
        case .graphicCircular:
            guard let image = quickIcon([42, 44.5, 47, 50]) else {
                handler(nil)
                return
            }
            let template = CLKComplicationTemplateGraphicCircularImage(
                imageProvider: CLKFullColorImageProvider(fullColorImage: image)
            )
            handler(CLKComplicationTimelineEntry(date: Date(), complicationTemplate: template))
        case .modularSmall:
            let template = CLKComplicationTemplateModularSmallRingText(
                textProvider: CLKTextProvider(format: "%@", "FAX"),
                fillFraction: 1,
                ringStyle: .closed
            )

            let timelineEntry = CLKComplicationTimelineEntry(date: Date(), complicationTemplate: template)
            handler(timelineEntry)
        case .utilitarianSmall:
            guard let image = UIImage(named: "Complication/Utilitarian") else {
                handler(nil)
                return
            }
            let template = CLKComplicationTemplateUtilitarianSmallSquare(
                imageProvider: CLKImageProvider(onePieceImage: image)
            )
            let timelineEntry = CLKComplicationTimelineEntry(date: Date(), complicationTemplate: template)
            handler(timelineEntry)
        case .circularSmall:
            let template =
                CLKComplicationTemplateCircularSmallSimpleText(textProvider: CLKTextProvider(format: "%@", "FAX"))
            let timelineEntry = CLKComplicationTimelineEntry(date: Date(), complicationTemplate: template)
            handler(timelineEntry)
        default:
            handler(nil)
        }
    }

    /// Every minute for half an hour, so the age is right and an old value turns grey in time, then every 5 minutes.
    func getTimelineEntries(
        for complication: CLKComplication,
        after date: Date,
        limit: Int,
        withHandler handler: @escaping ([CLKComplicationTimelineEntry]?) -> Void
    ) {
        guard complication.family == .graphicRectangular else {
            handler(nil)
            return
        }
        let state = WatchStateModel.savedState()
        let start = Date()
        let steps = Array(stride(from: 60.0, through: 30 * 60, by: 60)) +
            Array(stride(from: 35.0 * 60, through: Self.length, by: 5 * 60))
        let entries = steps
            .map { start.addingTimeInterval($0) }
            .filter { $0 > date }
            .prefix(max(limit, 0))
            .map { faceEntry(state, $0) }
        handler(entries)
    }

    // MARK: - Sample Templates

    func getLocalizableSampleTemplate(
        for complication: CLKComplication,
        withHandler handler: @escaping (CLKComplicationTemplate?) -> Void
    ) {
        guard complication.family == .graphicRectangular else {
            handler(nil)
            return
        }
        let now = Date()
        var sample = WatchState()
        sample.glucose = "112"
        sample.glucoseValue = 112
        sample.trend = "→"
        sample.delta = "+2"
        sample.glucoseDate = now
        sample.lowLimit = 70
        sample.highLimit = 180
        sample.readings = (0 ... 24).map { index in
            WatchReading(
                time: now.timeIntervalSince1970 - Double(24 - index) * 300,
                glucose: 112 + Int(22 * sin(Double(index) / 4))
            )
        }
        handler(CLKComplicationTemplateGraphicRectangularFullView(GlucoseFace(state: sample, date: now)))
    }
}

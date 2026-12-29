import ActivityKit
import Foundation

struct LiveActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        let bg: String
        let direction: String?
        let change: String
        let date: Date
        let iob: String
        let cob: String
        let loopDate: Date
        let eventual: String
        let mmol: Bool
        let readings: ValueSeries?
        let predictions: ActivityPredictions?
        let showChart: Bool
        let watchChart: Bool
        let watchPredictions: Bool
        let watchDelta: Bool
        let watchEventual: Bool
        let chartLowThreshold: Int16
        let chartHighThreshold: Int16
        /// Raw value in mg/dl, only used to pick the colour. Optional, so a card from an older build still decodes.
        var glucose: Int16? = nil
        /// How transparent the card on the lock screen is, 0 ... 1. Optional for the same reason.
        var transparency: Double? = nil
        /// The strip at the bottom of the card, only the most important one. Optional for the same reason.
        var strip: Strip? = nil

        func withoutPredictions() -> ContentState {
            ContentState(
                bg: bg,
                direction: direction,
                change: change,
                date: date,
                iob: iob,
                cob: cob,
                loopDate: loopDate,
                eventual: eventual,
                mmol: mmol,
                readings: readings,
                predictions: nil,
                showChart: showChart,
                watchChart: watchChart,
                watchPredictions: watchPredictions,
                watchDelta: watchDelta,
                watchEventual: watchEventual,
                chartLowThreshold: chartLowThreshold,
                chartHighThreshold: chartHighThreshold,
                glucose: glucose,
                transparency: transparency,
                strip: strip
            )
        }
    }

    /// Stays until its reason is gone or the user has postponed it
    struct Strip: Codable, Hashable {
        let kind: AlertKind
        let title: String
        let detail: String
    }

    struct ValueSeries: Codable, Hashable {
        let dates: [Date]
        let values: [Int16]
    }

    struct ActivityPredictions: Codable, Hashable {
        let iob: ValueSeries?
        let zt: ValueSeries?
        let cob: ValueSeries?
        let uam: ValueSeries?
    }

    let startDate: Date

    /// two missed readings
    static let staleInterval: TimeInterval = 12 * 60
}

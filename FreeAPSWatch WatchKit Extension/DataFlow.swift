import Foundation

struct WatchState: Codable {
    var glucose: String?
    var trend: String?
    var trendRaw: String?
    var delta: String?
    var glucoseDate: Date?
    var glucoseDateInterval: UInt64?
    var lastLoopDate: Date?
    var lastLoopDateInterval: UInt64?
    var bolusIncrement: Decimal?
    var maxCOB: Decimal?
    var maxBolus: Decimal?
    var carbsRequired: Decimal?
    var bolusRecommended: Decimal?
    var iob: Decimal?
    var cob: Decimal?
    var tempTargets: [TempTargetWatchPreset] = []
    var overrides: [OverridePresets_] = []
    var bolusAfterCarbs: Bool?
    var eventualBG: String?
    var eventualBGRaw: String?
    var displayOnWatch: AwConfig?
    var displayFatAndProteinOnWatch: Bool?
    var confirmBolusFaster: Bool?
    var profilesOrTempTargets: Bool?
    var useNewCalc: Bool?
    var isf: Decimal?
    var override: String?
    var target: Decimal?
    var carbRatio: Decimal?
    var eventualGlucose: Decimal?
    var deltaBG: Decimal?
    var minPredBG: Decimal?

    // For the glass screens and the watch face. Optional, and not sent to Garmin.
    var glucoseValue: Int?
    var lowLimit: Int?
    var highLimit: Int?
    var readings: [WatchReading]?
    var predictions: [Int]?
    var reservoir: Double?
    var reservoirText: String?
    var battery: Int?
    var cannulaDate: Date?
    var cannulaLimit: TimeInterval?
    var bolus: WatchBolus?
    var watchButtons: WatchButtons?

    var withoutGlassFields: WatchState {
        var state = self
        state.glucoseValue = nil
        state.lowLimit = nil
        state.highLimit = nil
        state.readings = nil
        state.predictions = nil
        state.reservoir = nil
        state.reservoirText = nil
        state.battery = nil
        state.cannulaDate = nil
        state.cannulaLimit = nil
        state.bolus = nil
        state.watchButtons = nil
        state.overrides = overrides.map {
            var preset = $0
            preset.minutes = nil
            preset.percentage = nil
            preset.target = nil
            return preset
        }
        state.tempTargets = tempTargets.map {
            var preset = $0
            preset.minutes = nil
            preset.value = nil
            return preset
        }
        return state
    }
}

/// Which buttons are on the first screen of the Apple Watch, next to bolus and food
enum WatchButtons: String, Codable, CaseIterable, Identifiable {
    case profile
    case target
    case both

    var id: String { rawValue }
}

/// The bolus which the pump is giving right now
struct WatchBolus: Codable, Equatable {
    /// Belongs to this one bolus, so that a late "Stop" never stops the next one
    let id: String
    /// 0 while it is not known yet
    var amount: Double
    /// From 0 to 1
    var progress: Double
}

/// One glucose value in mg/dL, the time in seconds since 1970
struct WatchReading: Codable {
    let time: Double
    let glucose: Int
}

struct TempTargetWatchPreset: Codable, Identifiable {
    let name: String
    let id: String
    let description: String
    let until: Date?
    var minutes: Int? = nil
    /// Only the number, in the unit of the user
    var value: String? = nil
}

struct OverridePresets_: Codable, Identifiable {
    let name: String
    let id: String
    let until: Date?
    let description: String
    var minutes: Int? = nil
    var percentage: Int? = nil
    /// Only the number, in the unit of the user. Empty when the target stays the same.
    var target: String? = nil
}

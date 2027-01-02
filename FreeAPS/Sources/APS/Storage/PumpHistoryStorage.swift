import Foundation
import LoopKit
import SwiftDate
import Swinject

protocol PumpHistoryObserver {
    func pumpHistoryDidUpdate(_ events: [PumpHistoryEvent])
}

protocol PumpHistoryStorage {
    func storePumpEvents(_ events: [NewPumpEvent])
    func storeEvents(_ events: [PumpHistoryEvent])
    func storeJournalCarbs(_ carbs: Int)
    func recent() -> [PumpHistoryEvent]
    func nightscoutTretmentsNotUploaded() -> [NigtscoutTreatment]
    func saveCancelTempEvents()
    func deleteInsulin(at date: Date)
    /// Only for a pump which keeps a temp basal as a percentage of its profile (Dana)
    @discardableResult func followBasalProfile(at date: Date) -> PercentTempBasal.Running?
}

final class BasePumpHistoryStorage: PumpHistoryStorage, Injectable {
    private let processQueue = DispatchQueue(label: "BasePumpHistoryStorage.processQueue")
    @Injected() private var storage: FileStorage!
    @Injected() private var broadcaster: Broadcaster!

    init(resolver: Resolver) {
        injectServices(resolver)
    }

    var concentration: (concentration: Double, increment: Double) {
        CoreDataStorage().insulinConcentration()
    }

    func storePumpEvents(_ events: [NewPumpEvent]) {
        guard !events.isEmpty else { return }

        let insulinConcentration = concentration
        processQueue.async {
            let storedEvents = self.recent()
            let eventsToStore = events.flatMap { event -> [PumpHistoryEvent] in
                let id = event.raw.md5String
                switch event.type {
                case .bolus:
                    guard let dose = event.dose else { return [] }
                    var amount = Decimal(string: dose.unitsInDeliverableIncrements.description)

                    if insulinConcentration.concentration != 1, var needingAdjustment = amount {
                        needingAdjustment *= Decimal(insulinConcentration.concentration)
                        amount = needingAdjustment
                            .roundBolusIncrements(increment: insulinConcentration.concentration * 0.05)
                    }

                    let minutes = Int((dose.endDate - dose.startDate).timeInterval / 60)
                    if let duplicatedEvent = storedEvents
                        .first(where: { x in
                            Int(x.timestamp.timeIntervalSince1970) == Int(event.date.timeIntervalSince1970) && x.type == .bolus })
                    {
                        return [PumpHistoryEvent(
                            id: duplicatedEvent.id,
                            type: .bolus,
                            timestamp: duplicatedEvent.timestamp,
                            amount: amount,
                            duration: minutes,
                            durationMin: nil,
                            rate: nil,
                            temp: nil,
                            carbInput: nil,
                            isSMB: dose.automatic,
                            isExternal: dose.manuallyEntered
                        )]
                    }

                    return [PumpHistoryEvent(
                        id: id,
                        type: .bolus,
                        timestamp: event.date,
                        amount: amount,
                        duration: minutes,
                        durationMin: nil,
                        rate: nil,
                        temp: nil,
                        carbInput: nil,
                        isSMB: dose.automatic,
                        isExternal: dose.manuallyEntered
                    )]
                case .tempBasal:
                    guard let dose = event.dose else { return [] }
                    var rate = Decimal(dose.unitsPerHour)

                    // Eventual adjustment for concentration
                    if insulinConcentration.concentration != 1, rate >= 0.05 {
                        rate *= Decimal(insulinConcentration.concentration)
                        rate = rate.roundBolusIncrements(increment: insulinConcentration.concentration * 0.05)
                    }

                    let minutes = (dose.endDate - dose.startDate).timeInterval / 60
                    let delivered = dose.deliveredUnits
                    let date = event.date

                    let isCancel = delivered != nil //! event.isMutable && delivered != nil
                    if isCancel {
                        // The pump was suspended: the running temp basal ends here and does not come back with the resume.
                        // The idea to close the stored event is from Trio (PumpHistoryStorage, updateMutablePumpEvent).
                        // The same when iAPS has cancelled it: the profile begins at that moment and no new one is sent.
                        guard events.contains(where: {
                            $0.type == .suspend || ($0.type == .basal && abs($0.date.timeIntervalSince(dose.endDate)) < 1)
                        }) else { return [] }
                        return PercentTempBasal.closed(in: storedEvents, at: dose.endDate)
                    }

                    return [
                        PumpHistoryEvent(
                            id: id,
                            type: .tempBasalDuration,
                            timestamp: date,
                            amount: nil,
                            duration: nil,
                            durationMin: Int(round(minutes)),
                            rate: nil,
                            temp: nil,
                            carbInput: nil
                        ),
                        PumpHistoryEvent(
                            id: "_" + id,
                            type: .tempBasal,
                            timestamp: date,
                            amount: nil,
                            duration: nil,
                            durationMin: nil,
                            rate: rate,
                            temp: .absolute,
                            carbInput: nil
                        )
                    ]
                case .suspend:
                    return [
                        PumpHistoryEvent(
                            id: id,
                            type: .pumpSuspend,
                            timestamp: event.date,
                            amount: nil,
                            duration: nil,
                            durationMin: nil,
                            rate: nil,
                            temp: nil,
                            carbInput: nil
                        )
                    ]
                case .resume:
                    return [
                        PumpHistoryEvent(
                            id: id,
                            type: .pumpResume,
                            timestamp: event.date,
                            amount: nil,
                            duration: nil,
                            durationMin: nil,
                            rate: nil,
                            temp: nil,
                            carbInput: nil
                        )
                    ]
                case .rewind:
                    return [
                        PumpHistoryEvent(
                            id: id,
                            type: .rewind,
                            timestamp: event.date,
                            amount: nil,
                            duration: nil,
                            durationMin: nil,
                            rate: nil,
                            temp: nil,
                            carbInput: nil
                        )
                    ]
                case .prime:
                    return [
                        PumpHistoryEvent(
                            id: id,
                            type: .prime,
                            timestamp: event.date,
                            amount: nil,
                            duration: nil,
                            durationMin: nil,
                            rate: nil,
                            temp: nil,
                            carbInput: nil
                        )
                    ]
                case .alarm:
                    return [
                        PumpHistoryEvent(
                            id: id,
                            type: .pumpAlarm,
                            timestamp: event.date,
                            note: event.title
                        )
                    ]
                default:
                    return []
                }
            }

            self.storeEvents(eventsToStore)
        }
    }

    func storeJournalCarbs(_ carbs: Int) {
        processQueue.async {
            let eventsToStore = [
                PumpHistoryEvent(
                    id: UUID().uuidString,
                    type: .journalCarbs,
                    timestamp: Date(),
                    amount: nil,
                    duration: nil,
                    durationMin: nil,
                    rate: nil,
                    temp: nil,
                    carbInput: carbs
                )
            ]
            self.storeEvents(eventsToStore)
        }
    }

    func storeEvents(_ events: [PumpHistoryEvent]) {
        processQueue.async {
            let file = OpenAPS.Monitor.pumpHistory
            var uniqEvents: [PumpHistoryEvent] = []
            self.storage.transaction { storage in
                storage.append(events, to: file, uniqBy: \.id)
                uniqEvents = storage.retrieve(file, as: [PumpHistoryEvent].self)?
                    .filter { $0.timestamp.addingTimeInterval(1.days.timeInterval) > Date() }
                    .sorted { $0.timestamp > $1.timestamp } ?? []
                storage.save(Array(uniqEvents), as: file)
            }
            self.broadcaster.notify(PumpHistoryObserver.self, on: self.processQueue) {
                $0.pumpHistoryDidUpdate(uniqEvents)
            }
        }
    }

    /// The Dana keeps a temp basal as a percentage of its profile. When the profile changes at the full hour, the real
    /// basal changes with it. From then on the history gets a part of its own with the real rate.
    /// Done within a transaction and not on processQueue, so that nobody has to wait for that queue.
    @discardableResult func followBasalProfile(at date: Date) -> PercentTempBasal.Running? {
        let file = OpenAPS.Monitor.pumpHistory
        var running: PercentTempBasal.Running?
        var added: [PumpHistoryEvent] = []
        var history: [PumpHistoryEvent] = []

        storage.transaction { storage in
            guard let stored = storage.retrieve(file, as: [PumpHistoryEvent].self),
                  let profile = storage.retrieve(OpenAPS.Settings.basalProfile, as: [BasalProfileEntry].self)
            else { return }

            let result = PercentTempBasal.parts(of: stored, profile: profile, until: date)
            running = result.running
            added = result.new
            guard !added.isEmpty else { return }

            storage.append(added, to: file, uniqBy: \.id)
            history = storage.retrieve(file, as: [PumpHistoryEvent].self)?
                .filter { $0.timestamp.addingTimeInterval(1.days.timeInterval) > Date() }
                .sorted { $0.timestamp > $1.timestamp } ?? []
            storage.save(history, as: file)
        }

        guard !added.isEmpty else { return running }
        for part in added where part.type == .tempBasal {
            debug(.deviceManager, "Temp basal follows the profile: \(part.rate ?? 0) U/h from \(part.timestamp)")
        }
        let updated = history
        processQueue.async {
            self.broadcaster.notify(PumpHistoryObserver.self, on: self.processQueue) {
                $0.pumpHistoryDidUpdate(updated)
            }
        }
        return running
    }

    func recent() -> [PumpHistoryEvent] {
        storage.retrieve(OpenAPS.Monitor.pumpHistory, as: [PumpHistoryEvent].self)?.reversed() ?? []
    }

    func deleteInsulin(at date: Date) {
        processQueue.sync {
            var allValues = storage.retrieve(OpenAPS.Monitor.pumpHistory, as: [PumpHistoryEvent].self) ?? []
            guard let entryIndex = allValues.firstIndex(where: { $0.timestamp == date }) else {
                return
            }
            allValues.remove(at: entryIndex)
            storage.save(allValues, as: OpenAPS.Monitor.pumpHistory)
            broadcaster.notify(PumpHistoryObserver.self, on: processQueue) {
                $0.pumpHistoryDidUpdate(allValues)
            }
        }
    }

    func determineBolusEventType(for event: PumpHistoryEvent) -> EventType {
        if event.isSMB ?? false {
            return .smb
        }
        if event.isExternal ?? false {
            return .isExternal
        }
        return event.type
    }

    func nightscoutTretmentsNotUploaded() -> [NigtscoutTreatment] {
        let events = recent()
        guard !events.isEmpty else { return [] }

        let temps: [NigtscoutTreatment] = events.reduce([]) { result, event in
            var result = result
            switch event.type {
            case .tempBasal:
                result.append(NigtscoutTreatment(
                    duration: nil,
                    rawDuration: nil,
                    rawRate: event,
                    absolute: event.rate,
                    rate: event.rate,
                    eventType: .nsTempBasal,
                    createdAt: event.timestamp,
                    enteredBy: NigtscoutTreatment.local,
                    bolus: nil,
                    insulin: nil,
                    notes: nil,
                    carbs: nil,
                    fat: nil,
                    protein: nil,
                    targetTop: nil,
                    targetBottom: nil
                ))
            case .tempBasalDuration:
                if var last = result.popLast(), last.eventType == .nsTempBasal, last.createdAt == event.timestamp {
                    last.duration = event.durationMin
                    last.rawDuration = event
                    result.append(last)
                }
            default: break
            }
            return result
        }

        let bolusesAndCarbs = events.compactMap { event -> NigtscoutTreatment? in
            switch event.type {
            case .bolus:
                let eventType = determineBolusEventType(for: event)
                return NigtscoutTreatment(
                    duration: event.duration,
                    rawDuration: nil,
                    rawRate: nil,
                    absolute: nil,
                    rate: nil,
                    eventType: eventType,
                    createdAt: event.timestamp,
                    enteredBy: NigtscoutTreatment.local,
                    bolus: event,
                    insulin: event.amount,
                    notes: nil,
                    carbs: nil,
                    fat: nil,
                    protein: nil,
                    targetTop: nil,
                    targetBottom: nil
                )
            case .journalCarbs:
                return NigtscoutTreatment(
                    duration: nil,
                    rawDuration: nil,
                    rawRate: nil,
                    absolute: nil,
                    rate: nil,
                    eventType: .nsCarbCorrection,
                    createdAt: event.timestamp,
                    enteredBy: NigtscoutTreatment.local,
                    bolus: nil,
                    insulin: nil,
                    notes: nil,
                    carbs: Decimal(event.carbInput ?? 0),
                    fat: nil,
                    protein: nil,
                    targetTop: nil,
                    targetBottom: nil,
                    creation_date: event.timestamp
                )
            default: return nil
            }
        }

        let misc = events.compactMap { event -> NigtscoutTreatment? in
            switch event.type {
            case .prime:
                return NigtscoutTreatment(
                    duration: event.duration,
                    rawDuration: nil,
                    rawRate: nil,
                    absolute: nil,
                    rate: nil,
                    eventType: .nsSiteChange,
                    createdAt: event.timestamp,
                    enteredBy: NigtscoutTreatment.local,
                    bolus: event,
                    insulin: nil,
                    notes: nil,
                    carbs: nil,
                    fat: nil,
                    protein: nil,
                    targetTop: nil,
                    targetBottom: nil
                )
            case .rewind:
                return NigtscoutTreatment(
                    duration: nil,
                    rawDuration: nil,
                    rawRate: nil,
                    absolute: nil,
                    rate: nil,
                    eventType: .nsInsulinChange,
                    createdAt: event.timestamp,
                    enteredBy: NigtscoutTreatment.local,
                    bolus: nil,
                    insulin: nil,
                    notes: nil,
                    carbs: nil,
                    fat: nil,
                    protein: nil,
                    targetTop: nil,
                    targetBottom: nil
                )
            case .pumpAlarm:
                return NigtscoutTreatment(
                    duration: 30, // minutes
                    rawDuration: nil,
                    rawRate: nil,
                    absolute: nil,
                    rate: nil,
                    eventType: .nsAnnouncement,
                    createdAt: event.timestamp,
                    enteredBy: NigtscoutTreatment.local,
                    bolus: nil,
                    insulin: nil,
                    notes: "Alarm \(String(describing: event.note)) \(event.type)",
                    carbs: nil,
                    fat: nil,
                    protein: nil,
                    targetTop: nil,
                    targetBottom: nil
                )
            default: return nil
            }
        }

        let uploaded = storage.retrieve(OpenAPS.Nightscout.uploadedPumphistory, as: [NigtscoutTreatment].self) ?? []

        let treatments = Array(Set([bolusesAndCarbs, temps, misc].flatMap { $0 }).subtracting(Set(uploaded)))

        return treatments.sorted { $0.createdAt! > $1.createdAt! }
    }

    func saveCancelTempEvents() {
        let basalID = UUID().uuidString
        let date = Date()

        let events = [
            PumpHistoryEvent(
                id: basalID,
                type: .tempBasalDuration,
                timestamp: date,
                amount: nil,
                duration: nil,
                durationMin: 0,
                rate: nil,
                temp: nil,
                carbInput: nil
            ),
            PumpHistoryEvent(
                id: "_" + basalID,
                type: .tempBasal,
                timestamp: date,
                amount: nil,
                duration: nil,
                durationMin: nil,
                rate: 0,
                temp: .absolute,
                carbInput: nil
            )
        ]

        storeEvents(events)
    }
}

/// Pure calculations on the stored temp basals. Nothing here talks to the pump.
enum PercentTempBasal {
    struct Running {
        /// The start of the temp basal as it was sent to the pump
        let start: Date
        /// The rate since the last change of the profile
        let rate: Decimal
    }

    /// Marks a part in the id. The other ids are hexadecimal, so they never have an h.
    private static let mark = "-h"

    /// The parts of the last temp basal which began with a full hour until now, when the profile changed there
    static func parts(
        of history: [PumpHistoryEvent],
        profile: [BasalProfileEntry],
        until date: Date
    ) -> (new: [PumpHistoryEvent], running: Running?) {
        let sent = history.filter { $0.type == .tempBasal && !$0.id.contains(mark) && $0.timestamp <= date }
        guard let temp = sent.max(by: { $0.timestamp < $1.timestamp }),
              let minutes = duration(of: temp, in: history)?.durationMin, minutes > 0,
              let rate = temp.rate, rate > 0
        else { return ([], nil) }

        let start = temp.timestamp
        var end = start.addingTimeInterval(Double(minutes) * 60)
        let pauses = history.filter { $0.type == .pumpSuspend && $0.timestamp >= start }.map(\.timestamp)
        if let pause = pauses.min() { end = min(end, pause) }

        let base = scheduled(profile, at: start)
        guard base > 0 else { return ([], nil) }
        let percent = (Double(truncating: rate as NSNumber) / base * 100).rounded()

        var new: [PumpHistoryEvent] = []
        var running: Running?
        var lastBase = base
        var hour = nextHour(after: start)
        while let begin = hour, begin < end, begin <= date {
            hour = nextHour(after: begin)
            let hourBase = scheduled(profile, at: begin)
            guard hourBase != lastBase else { continue }
            lastBase = hourBase

            let id = temp.id + mark + String(Int(begin.timeIntervalSince1970 / 3600))
            if let stored = history.first(where: { $0.id == id }) {
                running = Running(start: start, rate: stored.rate ?? 0)
                continue
            }
            let hourRate = Decimal(Int((percent * hourBase).rounded())) / 100
            let left = Int((end.timeIntervalSince(begin) / 60).rounded())
            running = Running(start: start, rate: hourRate)
            // In this order, like the temp basals from the pump
            new.append(PumpHistoryEvent(
                id: String(id.dropFirst()),
                type: .tempBasalDuration,
                timestamp: begin,
                durationMin: left
            ))
            new.append(PumpHistoryEvent(
                id: id,
                type: .tempBasal,
                timestamp: begin,
                rate: hourRate,
                temp: .absolute
            ))
        }
        return (new, running)
    }

    /// The temp basal which is running at this time, with the duration it really had
    static func closed(in history: [PumpHistoryEvent], at end: Date) -> [PumpHistoryEvent] {
        let begun = history.filter { $0.type == .tempBasal && $0.timestamp <= end }
        guard let temp = begun.max(by: { $0.timestamp < $1.timestamp }),
              let length = duration(of: temp, in: history), let minutes = length.durationMin
        else { return [] }

        let real = Int((end.timeIntervalSince(temp.timestamp) / 60).rounded())
        guard real < minutes else { return [] }
        let shorter = PumpHistoryEvent(
            id: length.id,
            type: .tempBasalDuration,
            timestamp: length.timestamp,
            durationMin: real
        )
        return [shorter, temp]
    }

    private static func duration(of temp: PumpHistoryEvent, in history: [PumpHistoryEvent]) -> PumpHistoryEvent? {
        let id = String(temp.id.dropFirst())
        return history.first { $0.type == .tempBasalDuration && $0.id == id }
    }

    private static func nextHour(after date: Date) -> Date? {
        Calendar.current.nextDate(
            after: date,
            matching: DateComponents(minute: 0, second: 0),
            matchingPolicy: .nextTime
        )
    }

    /// The Dana has one rate for each hour, the one of the profile at its beginning
    private static func scheduled(_ profile: [BasalProfileEntry], at date: Date) -> Double {
        let minutes = Calendar.current.component(.hour, from: date) * 60
        let entries = profile.sorted { $0.minutes < $1.minutes }
        guard let entry = entries.last(where: { $0.minutes <= minutes }) ?? entries.first else { return 0 }
        return Double(truncating: entry.rate as NSNumber)
    }
}

import Foundation
import SwiftDate

enum Config {
    static let treatWarningsAsErrors = true
    static let withSignPosts = false
    static let loopIntervalFiveMinutes = 270.seconds.timeInterval // 4.5 minutes
    static let loopIntervalOneMinute = 50.seconds.timeInterval
    static let eхpirationInterval = 10.minutes.timeInterval
    /// Between the temp basal and the SMB of the same loop, in seconds. Only for the Dana.
    static let pauseBeforeBolus: TimeInterval = 3
    /// Second try after a broken conversation with the pump: how long after the failure, in seconds
    static let retryDelays: [TimeInterval] = [5, 30]
    /// The next one after half a minute without a connection. Nothing was sent, and iOS gives less than a minute.
    static let retryDelayNotSent: TimeInterval = 2
    /// A try which comes later than this was held up by iOS and is not done any more
    static let retryTolerance: TimeInterval = 15
    /// After this time a try which never ended does not hold up the loop any longer
    static let retryLimit = 6.minutes.timeInterval
    /// A Dana which is well answers within 4 seconds after it is connected. After this time it is taken for silent.
    static let silentPumpLimit: TimeInterval = 8
    /// The clock of the pump is not set this close to midnight, when the pump starts its new day
    static let clockAwayFromMidnight = 10.minutes.timeInterval
    /// So often the clock of the pump is tried on one day, until it is set
    static let clockTries = 6
    /// Between two tries to stop a bolus, in seconds
    static let stopPause: TimeInterval = 5
    /// A stop without any answer counts as failed after this time
    static let stopLimit: TimeInterval = 45
}

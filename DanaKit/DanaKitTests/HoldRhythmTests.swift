@testable import DanaKit
import Foundation
import Testing

struct HoldRhythmTests {
    @Test func signalsComeFasterAfterTheAppWasAsleep() {
        var rhythm = HoldRhythm()
        #expect(!rhythm.begin(late: 0.2))
        #expect(rhythm.interval == HoldRhythm.calm)
        #expect(rhythm.begin(late: 60))
        #expect(rhythm.interval == HoldRhythm.fast)
    }

    @Test func connectsAtOnceAndThenLessOften() {
        var rhythm = HoldRhythm()
        #expect(rhythm.pause == 1)
        rhythm.failed()
        #expect(rhythm.pause == 5)
        for _ in 0 ..< 10 {
            rhythm.failed()
        }
        #expect(rhythm.pause == 60)
        rhythm.answered()
        #expect(rhythm.pause == 1)
    }

    /// Build 58 counted one failed try twice and waited 30 seconds
    @Test func aSilentPumpAndOneFailedTryWaitFifteenSeconds() {
        var rhythm = HoldRhythm()
        rhythm.failed()
        #expect(rhythm.pause == 5)
        rhythm.failed()
        #expect(rhythm.pause == 15)
    }
}

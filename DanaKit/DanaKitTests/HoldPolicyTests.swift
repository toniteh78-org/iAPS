@testable import DanaKit
import Foundation
import Testing

struct HoldPolicyTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func healthyConnectionStaysOpen() {
        #expect(!HoldPolicy().shouldClose(force: false, now: now))
    }

    @Test func forcedOrSilentConnectionIsClosed() {
        #expect(HoldPolicy().shouldClose(force: true, now: now))
        #expect(HoldPolicy(isSuspect: true).shouldClose(force: false, now: now))
    }

    @Test func releasedPumpWorksAsNormalUntilTheEnd() {
        let policy = HoldPolicy(releasedUntil: now.addingTimeInterval(600))
        #expect(policy.shouldClose(force: false, now: now))
        #expect(!policy.shouldClose(force: false, now: now.addingTimeInterval(600)))
    }

    @Test func suspendedPumpIsFreeUntilTheResume() {
        #expect(HoldPolicy(isSuspended: true).shouldClose(force: false, now: now))
        #expect(!HoldPolicy(isSuspended: false).shouldClose(force: false, now: now))
    }

    @Test func connectionIsNeverCheckedDuringABolus() {
        let policy = HoldPolicy(isSuspect: true)
        #expect(!policy.shouldCheck(isConnected: true, isBusy: false, isBolusing: true))
        #expect(policy.shouldCheck(isConnected: true, isBusy: false, isBolusing: false))
    }

    @Test func connectionIsNotCheckedWhenClosedOrBusy() {
        #expect(!HoldPolicy().shouldCheck(isConnected: false, isBusy: false, isBolusing: false))
        #expect(!HoldPolicy().shouldCheck(isConnected: true, isBusy: true, isBolusing: false))
    }

    @Test func holdIsOffByDefault() {
        #expect(!DanaKitPumpManagerState(rawValue: [:]).isHoldingConnection)
    }
}

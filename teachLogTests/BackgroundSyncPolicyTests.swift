import Foundation
import Testing
@testable import teachLog

struct BackgroundSyncPolicyTests {
    @Test func recoverableFailuresUseBoundedExponentialBackoff() async {
        let policy = BackgroundSyncPolicy()
        #expect(await policy.nextDelay(after: .recoverableFailure) == 10)
        #expect(await policy.nextDelay(after: .recoverableFailure) == 20)
        #expect(await policy.nextDelay(after: .recoverableFailure) == 40)
        #expect(await policy.nextDelay(after: .recoverableFailure) == 80)
        #expect(await policy.nextDelay(after: .recoverableFailure) == 160)
        #expect(await policy.nextDelay(after: .recoverableFailure) == 320)
    }

    @Test func successResetsBackoffAndFunctionalFailureDoesNotReschedule() async {
        let policy = BackgroundSyncPolicy()
        _ = await policy.nextDelay(after: .recoverableFailure)
        #expect(await policy.nextDelay(after: .success) == 15 * 60)
        #expect(await policy.nextDelay(after: .recoverableFailure) == 10)
        #expect(await policy.nextDelay(after: .functionalFailure) == nil)
        #expect(await policy.nextDelay(after: .expired) == 10)
    }
}

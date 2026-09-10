import Foundation
import Testing
@testable import teachLog

struct BackgroundSyncPolicyTests {
    @Test func recoverableFailuresUseBoundedExponentialBackoff() async {
        let policy = BackgroundSyncPolicy()
        #expect(await policy.nextDelay(after: .recoverableFailure) == 30 * 60)
        #expect(await policy.nextDelay(after: .recoverableFailure) == 60 * 60)
        #expect(await policy.nextDelay(after: .recoverableFailure) == 2 * 60 * 60)
        #expect(await policy.nextDelay(after: .recoverableFailure) == 4 * 60 * 60)
        #expect(await policy.nextDelay(after: .recoverableFailure) == 6 * 60 * 60)
        #expect(await policy.nextDelay(after: .recoverableFailure) == 6 * 60 * 60)
    }

    @Test func successResetsBackoffAndFunctionalFailureDoesNotReschedule() async {
        let policy = BackgroundSyncPolicy()
        _ = await policy.nextDelay(after: .recoverableFailure)
        #expect(await policy.nextDelay(after: .success) == 15 * 60)
        #expect(await policy.nextDelay(after: .recoverableFailure) == 30 * 60)
        #expect(await policy.nextDelay(after: .functionalFailure) == nil)
        #expect(await policy.nextDelay(after: .expired) == 30 * 60)
    }
}

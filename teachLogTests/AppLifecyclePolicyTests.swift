import SwiftUI
import Testing
@testable import teachLog

struct AppLifecyclePolicyTests {
    @Test func synchronizationRunsOnlyAfterReturningFromBackground() {
        #expect(AppLifecyclePolicy.shouldSynchronize(from: .background, to: .active))
        #expect(!AppLifecyclePolicy.shouldSynchronize(from: .inactive, to: .active))
        #expect(!AppLifecyclePolicy.shouldSynchronize(from: .active, to: .inactive))
        #expect(!AppLifecyclePolicy.shouldSynchronize(from: .active, to: .background))
    }
}

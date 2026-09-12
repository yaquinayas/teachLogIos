import Foundation
import Testing
@testable import teachLog

private actor ProfileHealthServiceStub: HealthProfileService {
    private(set) var connectCalls = 0
    private(set) var syncCalls = 0

    func status() -> HealthProfileSnapshot {
        .init(available: true, state: .notConfigured, lastSuccessfulSyncAt: nil)
    }
    func connectAndSynchronize() -> HealthProfileSnapshot {
        connectCalls += 1
        return .init(available: true, state: .ready, lastSuccessfulSyncAt: Date())
    }
    func synchronize() -> HealthProfileSnapshot {
        syncCalls += 1
        return .init(available: true, state: .ready, lastSuccessfulSyncAt: Date())
    }
}

private actor ProfileServiceStub: ProfileService {
    func load() -> ProfileSnapshot {
        .init(teacherID: UUID(), email: nil, contexts: [], onboardingCompleted: true,
              pendingSessions: 0, sessionsRequiringReview: 0)
    }
}

struct ProfileHealthTests {
    @MainActor @Test func healthAuthorizationRunsOnlyAfterExplicitAction() async {
        let health = ProfileHealthServiceStub()
        let model = ProfileViewModel(service: ProfileServiceStub(), healthService: health)
        await model.load()
        #expect(await health.connectCalls == 0)
        #expect(model.health?.state == .notConfigured)
        await model.connectHealth()
        #expect(await health.connectCalls == 1)
        #expect(model.health?.state == .ready)
    }
}

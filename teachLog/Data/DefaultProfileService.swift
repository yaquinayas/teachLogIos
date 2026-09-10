import Foundation

public actor DefaultProfileService: ProfileService {
    private let teacherID: UUID
    private let authentication: DefaultAuthenticationRepository
    private let onboarding: any OnboardingRepository
    private let contexts: any TeachingContextsRepository
    private let tracking: any TrackingRepository

    public init(teacherID: UUID, authentication: DefaultAuthenticationRepository,
                onboarding: any OnboardingRepository, contexts: any TeachingContextsRepository,
                tracking: any TrackingRepository) {
        self.teacherID = teacherID; self.authentication = authentication
        self.onboarding = onboarding; self.contexts = contexts; self.tracking = tracking
    }

    public func load() async throws -> ProfileSnapshot {
        guard try await authentication.teacherID() == teacherID else { throw AuthenticationError.sessionChanged }
        let username = try await authentication.username()
        let contextItems = try await contexts.contexts().items
        let completed = try await onboarding.isCompleted()
        let sessions = try await tracking.recentSessions(teacherID: teacherID, limit: Int.max)
        var pending = 0, review = 0
        for session in sessions {
            switch try await tracking.syncState(sessionID: session.id, teacherID: teacherID) {
            case .pending, .syncing: pending += 1
            case .error: review += 1
            case .synced: break
            }
        }
        return .init(teacherID: teacherID, username: username, contexts: contextItems, onboardingCompleted: completed,
                     pendingSessions: pending, sessionsRequiringReview: review)
    }
}

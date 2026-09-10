import Foundation

public struct ProfileSnapshot: Sendable {
    public let teacherID: UUID
    public let email: String?
    public let contexts: [TeachingContext]
    public let onboardingCompleted: Bool
    public let pendingSessions: Int
    public let sessionsRequiringReview: Int
}

public protocol ProfileService: Sendable {
    func load() async throws -> ProfileSnapshot
}

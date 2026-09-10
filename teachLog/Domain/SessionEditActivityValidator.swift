import Foundation

public enum SessionEditActivityError: Error, Equatable {
    case missingTeachingContext
    case unavailableActivity(UUID)
}

public protocol SessionEditActivityValidator: Sendable {
    func validate(_ draft: SessionEditDraft, teacherID: UUID) async throws
}

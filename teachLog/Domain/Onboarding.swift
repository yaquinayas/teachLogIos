import Foundation

public struct OnboardingForm: Sendable {
    public let id: String
    public let formID: String
    public let version: Int
    public let fields: [OnboardingField]
}

public struct OnboardingField: Sendable, Identifiable {
    public let id: String
    public let label: String
    public let kind: Kind
    public enum Kind: Sendable {
        case text
        case selection([Option])
    }
    public struct Option: Sendable, Identifiable {
        public let id: String
        public let label: String
    }
}

public protocol OnboardingRepository: Sendable {
    func isCompleted() async throws -> Bool
    func loadForm() async throws -> OnboardingForm
    func submit(_ answers: [String: String], form: OnboardingForm, submissionID: UUID) async throws
    func markCompleted() async throws
}

public enum OnboardingError: Error {
    case unsupportedStatus
    case unsupportedForm
    case submissionUnconfirmed
}

public struct OnboardingSubmission: Sendable, Equatable {
    public enum State: String, Sendable { case sending, confirmed }
    public let teacherID: UUID
    public let formID: UUID
    public let versionID: UUID
    public let submissionID: UUID
    public let state: State
}

public protocol OnboardingSubmissionStore: Sendable {
    func read(teacherID: UUID, formID: UUID) async throws -> OnboardingSubmission?
    func save(_ submission: OnboardingSubmission) async throws
    func remove(teacherID: UUID, formID: UUID) async throws
    func wasCompleted(teacherID: UUID) async throws -> Bool
    func setCompleted(_ completed: Bool, teacherID: UUID) async throws
}

import Foundation

protocol RetrospectiveDraftStoring: Sendable {
    func retrospectiveDraft(teacherID: UUID) async throws -> RetrospectiveDraft?
    func saveRetrospective(_ draft: RetrospectiveDraft, teacherID: UUID) async throws
    func discardRetrospective(id: UUID, teacherID: UUID) async throws
    func prepareRetrospective(_ draft: RetrospectiveDraft, teacherID: UUID, at: Date) async throws -> PreparedSessionEdit
}

protocol RetrospectiveRecording: Sendable {
    func load() async throws -> RetrospectiveDraft?
    func save(_ draft: RetrospectiveDraft) async throws
    func discard(_ draft: RetrospectiveDraft) async throws
    func prepare(_ draft: RetrospectiveDraft) async throws
}

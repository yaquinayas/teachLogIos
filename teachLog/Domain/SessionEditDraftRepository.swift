import Foundation

public struct PreparedSessionEdit: Sendable, Equatable {
    public let batchID: UUID
    public let eventIDs: [UUID]
}

public protocol SessionEditDraftRepository: Sendable {
    func saveDraft(_ draft: SessionEditDraft, teacherID: UUID) async throws
    func loadDraft(sessionID: UUID, teacherID: UUID) async throws -> SessionEditDraft?
    func discardDraft(sessionID: UUID, teacherID: UUID) async throws
    func prepareDraft(sessionID: UUID, teacherID: UUID, at: Date) async throws -> PreparedSessionEdit
}

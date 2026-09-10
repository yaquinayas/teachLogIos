import Foundation

public enum SessionTimeEditorState: Sendable {
    case draft(SessionEditDraft)
    case prepared(PreparedSessionEdit, SyncState)
}

public protocol SessionTimeEditing: Sendable {
    func open(sessionID: UUID) async throws -> SessionTimeEditorState
    func save(_ draft: SessionEditDraft) async throws
    func prepare(_ draft: SessionEditDraft) async throws -> PreparedSessionEdit
    func discard(sessionID: UUID) async throws
    func synchronize() async throws
}

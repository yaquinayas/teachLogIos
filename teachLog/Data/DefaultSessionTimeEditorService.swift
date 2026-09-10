import Foundation

actor DefaultSessionTimeEditorService: SessionTimeEditing {
    private let teacherID: UUID
    private let authentication: DefaultAuthenticationRepository
    private let tracking: any TrackingRepository
    private let drafts: any SessionEditDraftRepository
    private let validator: any SessionEditActivityValidator
    private let sync: TrackingSyncService
    private let conflicts: (any SessionConflictChecking)?

    init(teacherID: UUID, authentication: DefaultAuthenticationRepository, tracking: any TrackingRepository,
         drafts: any SessionEditDraftRepository, validator: any SessionEditActivityValidator, sync: TrackingSyncService,
         conflicts: (any SessionConflictChecking)? = nil) {
        self.teacherID = teacherID; self.authentication = authentication; self.tracking = tracking
        self.drafts = drafts; self.validator = validator; self.sync = sync; self.conflicts = conflicts
    }

    private func verifyOwner() async throws {
        guard try await authentication.teacherID() == teacherID else { throw AuthenticationError.sessionChanged }
    }

    func open(sessionID: UUID) async throws -> SessionTimeEditorState {
        try await verifyOwner()
        do {
            if let draft = try await drafts.loadDraft(sessionID: sessionID, teacherID: teacherID) {
                guard try await tracking.session(id: sessionID, teacherID: teacherID) == draft.original else {
                    throw SessionEditDraftError.staleSession
                }
                try await verifyOwner()
                return .draft(draft)
            }
        } catch SessionEditDraftError.draftAlreadyPrepared {
            let receipt = try await drafts.prepareDraft(sessionID: sessionID, teacherID: teacherID, at: Date())
            let state = try await tracking.syncState(sessionID: sessionID, teacherID: teacherID)
            try await verifyOwner()
            if state != .synced { return .prepared(receipt, state) }
            try await drafts.finishPreparedDraft(sessionID: sessionID, teacherID: teacherID, receipt: receipt)
        }
        let session = try await tracking.session(id: sessionID, teacherID: teacherID)
        let draft = try SessionEditDraft(session: session)
        try await verifyOwner()
        try await drafts.saveDraft(draft, teacherID: teacherID)
        try await verifyOwner()
        return .draft(draft)
    }

    func save(_ draft: SessionEditDraft) async throws {
        try await verifyOwner()
        try await drafts.saveDraft(draft, teacherID: teacherID)
        try await verifyOwner()
    }

    func prepare(_ draft: SessionEditDraft) async throws -> PreparedSessionEdit {
        try await verifyOwner()
        if draft.startedAt != draft.original.startedAt || draft.endedAt != draft.original.endedAt {
            guard let conflicts else { throw SessionConflictError.verificationUnavailable }
            let report = try await conflicts.check(startedAt: draft.startedAt, endedAt: draft.endedAt, excluding: draft.original.id)
            guard report.sessions.isEmpty else { throw SessionConflictError.conflictingSessions(report.sessions) }
            guard report.canProceed else { throw SessionConflictError.verificationUnavailable }
        }
        try await validator.validate(draft, teacherID: teacherID)
        try await verifyOwner()
        let receipt = try await drafts.prepareDraft(expectedDraft: draft, teacherID: teacherID, at: Date())
        try await verifyOwner()
        return receipt
    }

    func discard(sessionID: UUID) async throws {
        try await verifyOwner()
        try await drafts.discardDraft(sessionID: sessionID, teacherID: teacherID)
        try await verifyOwner()
    }

    func synchronize() async throws {
        try await verifyOwner()
        try await sync.synchronize(teacherID: teacherID)
        try await verifyOwner()
    }
}

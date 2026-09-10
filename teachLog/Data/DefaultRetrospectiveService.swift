import Foundation

actor DefaultRetrospectiveService: RetrospectiveRecording {
    let teacherID: UUID
    let authentication: DefaultAuthenticationRepository
    let repository: any RetrospectiveDraftStoring
    let cache: any CatalogCache
    let conflicts: any SessionConflictChecking
    let sync: TrackingSyncService
    init(teacherID: UUID, authentication: DefaultAuthenticationRepository, repository: any RetrospectiveDraftStoring,
         cache: any CatalogCache, conflicts: any SessionConflictChecking, sync: TrackingSyncService) {
        self.teacherID = teacherID; self.authentication = authentication; self.repository = repository
        self.cache = cache; self.conflicts = conflicts; self.sync = sync
    }
    private func verify() async throws {
        guard try await authentication.teacherID() == teacherID else { throw AuthenticationError.sessionChanged }
    }
    func load() async throws -> RetrospectiveDraft? {
        try await verify(); let draft = try await repository.retrospectiveDraft(teacherID: teacherID)
        try await verify(); return draft
    }
    func save(_ draft: RetrospectiveDraft) async throws {
        try await verify(); try await repository.saveRetrospective(draft, teacherID: teacherID); try await verify()
    }
    func discard(_ draft: RetrospectiveDraft) async throws {
        try await verify(); try await repository.discardRetrospective(id: draft.id, teacherID: teacherID); try await verify()
    }
    func prepare(_ draft: RetrospectiveDraft) async throws {
        try await verify()
        try draft.validate(now: Date())
        guard let contexts = try await cache.contexts(teacherID: teacherID), contexts.items.contains(where: { $0.id == draft.context.id }) else {
            throw LiveSessionError.invalidSelection
        }
        for id in Set(draft.periods.compactMap { $0.activity?.id }) {
            guard let activity = try await cache.activity(id: id, teacherID: teacherID, contextID: draft.context.id),
                  activity.isActive, activity.teachingContextId == draft.context.id else { throw SessionEditActivityError.unavailableActivity(id) }
        }
        let report = try await conflicts.check(startedAt: draft.startedAt, endedAt: draft.endedAt, excluding: nil)
        guard report.sessions.isEmpty else { throw SessionConflictError.conflictingSessions(report.sessions) }
        guard report.canProceed else { throw SessionConflictError.verificationUnavailable }
        try await verify()
        _ = try await repository.prepareRetrospective(draft, teacherID: teacherID, at: Date())
        try await verify()
        Task { [sync, teacherID] in try? await sync.synchronize(teacherID: teacherID) }
    }
}

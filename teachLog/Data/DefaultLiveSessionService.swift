import Foundation

actor DefaultLiveSessionService: LiveSessionService, SessionRecovering {
    private let teacherID: UUID
    private let authentication: DefaultAuthenticationRepository
    private let tracking: any TrackingRepository
    private let cache: any CatalogCache
    private let remote: any RemoteSessions
    private let sync: TrackingSyncService
    private var mutating = false
    private var verificationPending = true
    private var remoteConflict = false
    private var lastRemoteCheck: Date?

    init(teacherID: UUID, authentication: DefaultAuthenticationRepository, tracking: any TrackingRepository,
         cache: any CatalogCache, remote: any RemoteSessions, sync: TrackingSyncService) {
        self.teacherID = teacherID; self.authentication = authentication; self.tracking = tracking
        self.cache = cache; self.remote = remote; self.sync = sync
    }
    private func verifyOwner() async throws {
        guard try await authentication.teacherID() == teacherID else { throw AuthenticationError.sessionChanged }
    }
    func snapshot() async throws -> LiveSessionSnapshot {
        try await verifyOwner()
        let active = try await tracking.activeSession(teacherID: teacherID)
        let recent = try await tracking.recentSessions(teacherID: teacherID, limit: 20)
        var states: [UUID: SyncState] = [:], names: [UUID: String] = [:]
        for session in recent + (active.map { [$0] } ?? []) {
            states[session.id] = try await tracking.syncState(sessionID: session.id, teacherID: teacherID)
            for segment in session.segments {
                if let name = segment.activity.name { names[segment.activity.id] = name }
                else if let context = session.teachingContextId,
                        let item = try await cache.activity(id: segment.activity.id, teacherID: teacherID, contextID: context) {
                    names[segment.activity.id] = item.name
                }
            }
        }
        try await verifyOwner()
        return LiveSessionSnapshot(active: active, recent: recent, syncStates: states, activityNames: names,
                                   remoteVerificationPending: verificationPending, remoteConflict: remoteConflict)
    }
    func refreshRemote() async throws {
        try await verifyOwner()
        do {
            let remoteSnapshot = try await remote.active()
            try await verifyOwner()
            let local = try await tracking.activeSession(teacherID: teacherID)
            lastRemoteCheck = Date()
            if let remoteSnapshot {
                let remoteSession = remoteSnapshot.session
                guard remoteSession.state == .started || remoteSession.state == .paused else { throw TrackingError.invalidStoredData }
                if let local, local.id != remoteSession.id {
                    remoteConflict = true; verificationPending = false
                    throw LiveSessionError.remoteConflict
                }
                try await tracking.importRemote(remoteSnapshot, teacherID: teacherID)
            } else if let local {
                let syncState = try await tracking.syncState(sessionID: local.id, teacherID: teacherID)
                if local.version != nil || syncState == .synced {
                    let latest = try await remote.detail(id: local.id)
                    try await verifyOwner()
                    try await tracking.importRemote(latest, teacherID: teacherID)
                }
            }
            remoteConflict = false; verificationPending = false
        } catch {
            lastRemoteCheck = Date()
            if !remoteConflict { verificationPending = true }
            throw error
        }
    }
    func start(contextID: UUID, activity: ActivityDefinition) async throws {
        guard !mutating else { throw LiveSessionError.operationInProgress }
        mutating = true; defer { mutating = false }
        try await verifyOwner()
        guard let contexts = try await cache.contexts(teacherID: teacherID), contexts.items.contains(where: { $0.id == contextID }) else {
            throw LiveSessionError.invalidSelection
        }
        try await validate(activity, contextID: contextID)
        if lastRemoteCheck == nil || Date().timeIntervalSince(lastRemoteCheck!) > 15 {
            do { try await refreshRemote() }
            catch { if !permitsCachedData(error) { throw error } }
        }
        guard !remoteConflict else { throw LiveSessionError.remoteConflict }
        try await verifyOwner()
        _ = try await tracking.start(teacherID: teacherID, contextID: contextID, activity: .init(id: activity.id, name: activity.name), at: Date())
        // Failure to update recent choices must not undo or misreport a saved session.
        try? await cache.markUsed(activity, teacherID: teacherID, at: Date())
    }
    func pause() async throws { try await mutate { _ in .sessionPaused } }
    func complete() async throws { try await mutate { _ in .sessionCompleted } }
    func resume(activity: ActivityDefinition?) async throws {
        try await mutate { session in
            let id: UUID?
            if let activity {
                guard let context = session.teachingContextId else { throw LiveSessionError.invalidSelection }
                try await self.validate(activity, contextID: context); id = activity.id
            } else {
                guard session.segments.last != nil else { throw LiveSessionError.invalidSelection }
                id = nil
            }
            return .sessionResumed(segmentId: UUID(), activityDefinitionId: id)
        }
        if let activity { try? await cache.markUsed(activity, teacherID: teacherID, at: Date()) }
    }
    func changeActivity(_ activity: ActivityDefinition) async throws {
        try await mutate { session in
            guard let context = session.teachingContextId else { throw LiveSessionError.invalidSelection }
            try await self.validate(activity, contextID: context)
            return .activityStarted(segmentId: UUID(), activityDefinitionId: activity.id)
        }
        try? await cache.markUsed(activity, teacherID: teacherID, at: Date())
    }
    private func mutate(_ event: (ActivitySession) async throws -> ActivityEvent) async throws {
        guard !mutating else { throw LiveSessionError.operationInProgress }
        mutating = true; defer { mutating = false }
        try await verifyOwner()
        guard let session = try await tracking.activeSession(teacherID: teacherID) else { throw TrackingError.sessionNotFound }
        let payload = try await event(session)
        try await verifyOwner()
        _ = try await tracking.apply(payload, sessionID: session.id, teacherID: teacherID, at: Date())
    }
    func completeRecovered(at: Date) async throws -> UUID {
        guard !mutating else { throw LiveSessionError.operationInProgress }
        mutating = true; defer { mutating = false }
        try await verifyOwner()
        guard at <= Date(), let session = try await tracking.activeSession(teacherID: teacherID) else { throw TrackingError.invalidTimestamp }
        _ = try await tracking.apply(.sessionCompleted, sessionID: session.id, teacherID: teacherID, at: at)
        try await verifyOwner()
        return session.id
    }
    func discardRecovered() async throws {
        guard !mutating else { throw LiveSessionError.operationInProgress }
        mutating = true; defer { mutating = false }
        try await verifyOwner()
        guard let session = try await tracking.activeSession(teacherID: teacherID) else { throw TrackingError.sessionNotFound }
        if try await tracking.discardNeverAttempted(sessionID: session.id, teacherID: teacherID) { return }
        // An attempted upload may already exist remotely. Never physically delete it.
        let snapshot = try await remote.detail(id: session.id)
        try await verifyOwner()
        guard snapshot.teacherID == teacherID, snapshot.session.id == session.id,
              snapshot.session.state == .started || snapshot.session.state == .paused else { throw LiveSessionError.remoteConflict }
        _ = try await tracking.apply(.sessionCancelled(reason: nil), sessionID: session.id, teacherID: teacherID, at: Date())
    }

    private func validate(_ activity: ActivityDefinition, contextID: UUID) async throws {
        guard activity.isActive, activity.teachingContextId == contextID,
              let cached = try await cache.activity(id: activity.id, teacherID: teacherID, contextID: contextID), cached.isActive else {
            throw LiveSessionError.invalidSelection
        }
    }
    func synchronize() async throws {
        try await verifyOwner()
        guard !remoteConflict else { throw LiveSessionError.remoteConflict }
        // Enter the coordinator even when the only records are interrupted
        // attempts: those are not returned by pendingEvents until recovered.
        try await sync.synchronize(teacherID: teacherID)
        for _ in 0..<10 {
            let before = try await tracking.pendingEvents(teacherID: teacherID, limit: 100)
            guard !before.isEmpty else { return }
            try await sync.synchronize(teacherID: teacherID)
            let after = try await tracking.pendingEvents(teacherID: teacherID, limit: 100)
            if before.map(\.id) == after.map(\.id) { return }
            try await verifyOwner()
        }
    }
}

import Foundation

actor DefaultSessionConflictService: SessionConflictChecking {
    private let teacherID: UUID
    private let authentication: DefaultAuthenticationRepository
    private let tracking: any TrackingRepository
    private let remote: any SessionHistoryRemote

    init(teacherID: UUID, authentication: DefaultAuthenticationRepository,
         tracking: any TrackingRepository, remote: any SessionHistoryRemote) {
        self.teacherID = teacherID; self.authentication = authentication
        self.tracking = tracking; self.remote = remote
    }

    private func verifyOwner() async throws {
        guard try await authentication.teacherID() == teacherID else { throw AuthenticationError.sessionChanged }
    }

    func check(startedAt: Date, endedAt: Date, excluding sessionID: UUID?) async throws -> SessionConflictReport {
        try await verifyOwner()
        let local = try await tracking.recentSessions(teacherID: teacherID, limit: Int.max)
        let localConflicts = try SessionConflictDetector.conflicts(startedAt: startedAt, endedAt: endedAt,
                                                                  excluding: sessionID, sessions: local)
        var found = Dictionary(uniqueKeysWithValues: localConflicts.map { ($0.id, $0) })
        var seen = Set<UUID>(), offset = 0
        do {
            while true {
                // A lower start filter would miss sessions starting earlier and crossing this range.
                let page = try await remote.page(limit: 50, offset: offset, filter: .init(startedTo: endedAt))
                try await verifyOwner()
                guard page.count <= 50 else { throw SessionConflictError.incompletePage }
                for snapshot in page {
                    guard snapshot.teacherID == teacherID, seen.insert(snapshot.session.id).inserted else {
                        throw SessionConflictError.incompletePage
                    }
                }
                let conflicts = try SessionConflictDetector.conflicts(startedAt: startedAt, endedAt: endedAt,
                    excluding: sessionID, sessions: page.map(\.session))
                // Retain local conflicts even if a remote version differs: reconciliation is separate.
                for conflict in conflicts where found[conflict.id] == nil { found[conflict.id] = conflict }
                if page.count < 50 { break }
                offset += page.count
            }
        } catch {
            try await verifyOwner()
            if error is AuthenticationError || (error as? HTTPError) == .status(401) { throw error }
            return .init(sessions: found.values.sorted { $0.startedAt < $1.startedAt }, remoteVerified: false,
                         offlineCommitAllowed: (error as? URLError).map { [.notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed].contains($0.code) } ?? false)
        }
        try await verifyOwner()
        return .init(sessions: found.values.sorted { $0.startedAt < $1.startedAt }, remoteVerified: true)
    }
}

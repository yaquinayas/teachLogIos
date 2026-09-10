import Foundation

struct SessionConflictReport: Sendable {
    let sessions: [ActivitySession]
    let remoteVerified: Bool
    var offlineCommitAllowed: Bool = false
    var canProceed: Bool { (remoteVerified || offlineCommitAllowed) && sessions.isEmpty }
}

enum SessionConflictError: Error, Equatable {
    case invalidRange, invalidSession, incompletePage, overlap, verificationUnavailable
    case conflictingSessions([ActivitySession])
}

protocol SessionConflictChecking: Sendable {
    func check(startedAt: Date, endedAt: Date, excluding sessionID: UUID?) async throws -> SessionConflictReport
}

enum SessionConflictDetector {
    /// Half-open intervals: touching endpoints do not overlap. Open sessions
    /// remain occupied until explicitly completed; pauses do not release the session range.
    static func conflicts(startedAt: Date, endedAt: Date, excluding id: UUID?,
                          sessions: [ActivitySession]) throws -> [ActivitySession] {
        guard startedAt.timeIntervalSince1970.isFinite, endedAt.timeIntervalSince1970.isFinite,
              startedAt < endedAt else { throw SessionConflictError.invalidRange }
        return try sessions.filter { session in
            guard session.id != id, session.state != .cancelled else { return false }
            guard session.startedAt.timeIntervalSince1970.isFinite else { throw SessionConflictError.invalidSession }
            if let end = session.endedAt {
                guard end.timeIntervalSince1970.isFinite, end > session.startedAt else { throw SessionConflictError.invalidSession }
                return session.startedAt < endedAt && startedAt < end
            }
            guard session.state == .started || session.state == .paused else { throw SessionConflictError.invalidSession }
            return session.startedAt < endedAt
        }
    }
}

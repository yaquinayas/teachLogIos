import Foundation

public struct LiveSessionSnapshot: Sendable {
    public let active: ActivitySession?
    public let recent: [ActivitySession]
    public let syncStates: [UUID: SyncState]
    public let activityNames: [UUID: String]
    public let remoteVerificationPending: Bool
    public let remoteConflict: Bool
}

public protocol LiveSessionService: Sendable {
    func snapshot() async throws -> LiveSessionSnapshot
    func refreshRemote() async throws
    func start(contextID: UUID, activity: ActivityDefinition) async throws
    func pause() async throws
    func resume(activity: ActivityDefinition?) async throws
    func changeActivity(_ activity: ActivityDefinition) async throws
    func complete() async throws
    func synchronize() async throws
}

public protocol RemoteSessions: Sendable {
    func active() async throws -> RemoteSessionSnapshot?
    func detail(id: UUID) async throws -> RemoteSessionSnapshot
}

public enum LiveSessionError: Error {
    case operationInProgress, remoteConflict, invalidSelection, sessionChanged
}

public protocol SessionRecovering: Sendable {
    func completeRecovered(at: Date) async throws -> UUID
    func discardRecovered() async throws
}

public enum SessionRecoveryPolicy {
    public static func requiresRecovery(_ session: ActivitySession, at now: Date) -> Bool {
        (session.state == .started || session.state == .paused)
            && now.timeIntervalSince(session.startedAt) >= 4 * 60 * 60
    }
}

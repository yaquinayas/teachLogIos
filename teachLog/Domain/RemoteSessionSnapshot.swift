import Foundation

/// The session and its event identities come from the same server detail response.
/// Presence here is evidence for reconciliation, never a replacement for a batch ACK.
public struct RemoteSessionSnapshot: Sendable {
    public let session: ActivitySession
    public let teacherID: UUID
    public let recordedEventIDs: Set<UUID>
}

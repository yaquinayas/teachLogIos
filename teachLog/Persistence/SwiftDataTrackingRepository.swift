import Foundation
import SwiftData

/// Compose a single instance for the shared container so sequence reservations
/// and session mutations are serialized through this actor.
@ModelActor
actor SwiftDataTrackingRepository: TrackingRepository {
    func discardNeverAttempted(sessionID: UUID, teacherID: UUID) throws -> Bool {
        try transaction {
            let session = try find(id: sessionID, teacherID: teacherID)
            guard session.state == SessionState.started.rawValue || session.state == SessionState.paused.rawValue else {
                throw TrackingError.invalidTransition
            }
            let records = try modelContext.fetch(FetchDescriptor<PendingEventRecord>(predicate: #Predicate {
                $0.teacherId == teacherID && $0.sessionId == sessionID
            }))
            guard session.version == nil, !records.isEmpty,
                  records.contains(where: { $0.eventType == "SessionStarted" }),
                  records.allSatisfy({ $0.attemptCount == 0 && $0.lastAttemptAt == nil && $0.syncState == "PENDING" }) else { return false }
            for record in records { modelContext.delete(record) }
            modelContext.delete(session)
            return true
        }
    }

    func start(teacherID: UUID, contextID: UUID, activity: ActivityReference, at: Date) throws -> ActivitySession {
        guard at.timeIntervalSince1970.isFinite else { throw TrackingError.invalidTimestamp }
        return try transaction {
            guard try activeSession(teacherID: teacherID) == nil else { throw TrackingError.activeSessionExists }
            let record = SessionRecord(id: UUID(), teacherID: teacherID, contextID: contextID, startedAt: at)
            modelContext.insert(record)
            let segmentID = UUID()
            try addSegment(id: segmentID, activity: activity, record: record, at: at)
            try append(.sessionStarted(captureMode: .live, teachingContextId: contextID), to: record, at: at)
            try append(.activityStarted(segmentId: segmentID, activityDefinitionId: activity.id), to: record, at: at)
            return try domain(record)
        }
    }

    func apply(_ event: ActivityEvent, sessionID: UUID, teacherID: UUID, at: Date) throws -> ActivitySession {
        try transaction {
            let record = try find(id: sessionID, teacherID: teacherID)
            guard at.timeIntervalSince1970.isFinite, at > record.startedAt else { throw TrackingError.invalidTimestamp }
            let events = try modelContext.fetch(FetchDescriptor<PendingEventRecord>(
                predicate: #Predicate { $0.teacherId == teacherID && $0.sessionId == sessionID },
                sortBy: [SortDescriptor(\.occurredAt, order: .reverse)]))
            if let last = events.first, at < last.occurredAt { throw TrackingError.invalidTimestamp }
            guard let state = SessionState(rawValue: record.state) else { throw TrackingError.invalidStoredData }
            switch event {
            case .sessionPaused:
                guard state == .started else { throw TrackingError.invalidTransition }
                try closeSegments(record, at: at)
                let pause = SessionPauseRecord(sessionID: sessionID, startedAt: at)
                modelContext.insert(pause)
                record.pauses.append(pause)
                record.state = SessionState.paused.rawValue
            case .sessionResumed(let segmentID, let activityID):
                guard state == .paused else { throw TrackingError.invalidTransition }
                guard let resolvedActivity = activityID ?? record.segments.max(by: { $0.startedAt < $1.startedAt })?.activityDefinitionId else {
                    throw TrackingError.invalidTransition
                }
                try closePause(record, at: at)
                try addSegment(id: segmentID, activity: .init(id: resolvedActivity, name: nil), record: record, at: at)
                record.state = SessionState.started.rawValue
            case .activityStarted(let segmentID, let activityID):
                guard state == .started else { throw TrackingError.invalidTransition }
                try closeSegments(record, at: at)
                try addSegment(id: segmentID, activity: .init(id: activityID, name: nil), record: record, at: at)
            case .sessionCompleted, .sessionCancelled:
                guard state == .started || state == .paused else { throw TrackingError.invalidTransition }
                if state == .started { try closeSegments(record, at: at) }
                else { try closePause(record, at: at) }
                record.endedAt = at
                if case .sessionCompleted = event { record.state = SessionState.completed.rawValue }
                else { record.state = SessionState.cancelled.rawValue }
            default: throw TrackingError.unsupportedEvent
            }
            try append(event, to: record, at: at)
            return try domain(record)
        }
    }

    func activeSession(teacherID: UUID) throws -> ActivitySession? {
        let records = try modelContext.fetch(FetchDescriptor<SessionRecord>(predicate: #Predicate {
            $0.teacherId == teacherID && ($0.state == "STARTED" || $0.state == "PAUSED")
        }))
        guard records.count <= 1 else { throw TrackingError.invalidStoredData }
        return try records.first.map(domain)
    }

    func session(id: UUID, teacherID: UUID) throws -> ActivitySession { try domain(find(id: id, teacherID: teacherID)) }

    func recentSessions(teacherID: UUID, limit: Int) throws -> [ActivitySession] {
        guard limit > 0 else { return [] }
        var descriptor = FetchDescriptor<SessionRecord>(predicate: #Predicate { $0.teacherId == teacherID }, sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        descriptor.fetchLimit = limit
        return try modelContext.fetch(descriptor).map(domain)
    }
    func hasNonCancelledSession(teacherID: UUID, overlapping interval: DateInterval) throws -> Bool {
        let start = interval.start
        let end = interval.end
        let descriptor = FetchDescriptor<SessionRecord>(predicate: #Predicate {
            $0.teacherId == teacherID && $0.state != "CANCELLED" && $0.startedAt < end
        })
        return try modelContext.fetch(descriptor).contains { record in
            record.endedAt.map { $0 > start } ?? true
        }
    }
    func syncState(sessionID: UUID, teacherID: UUID) throws -> SyncState {
        let records = try modelContext.fetch(FetchDescriptor<PendingEventRecord>(predicate: #Predicate { $0.teacherId == teacherID && $0.sessionId == sessionID }))
        let states = try records.map { record in
            guard let state = SyncState(rawValue: record.syncState) else { throw TrackingError.invalidStoredData }; return state
        }
        if states.contains(.error) { return .error }
        if states.contains(.syncing) { return .syncing }
        if states.contains(.pending) { return .pending }
        return .synced
    }
    func importRemote(_ session: ActivitySession, teacherID: UUID) throws {
        try importRemote(session, teacherID: teacherID, recordedEventIDs: nil)
    }

    func importRemote(_ snapshot: RemoteSessionSnapshot, teacherID: UUID) throws {
        guard snapshot.teacherID == teacherID else { throw TrackingError.invalidStoredData }
        try importRemote(snapshot.session, teacherID: teacherID, recordedEventIDs: snapshot.recordedEventIDs)
    }

    private func importRemote(_ session: ActivitySession, teacherID: UUID, recordedEventIDs: Set<UUID>?) throws {
        try validateRemote(session)
        try transaction {
            let sessionID = session.id
            if let active = try activeSession(teacherID: teacherID), active.id != sessionID,
               session.state == .started || session.state == .paused { throw LiveSessionError.remoteConflict }
            let localEvents = try modelContext.fetch(FetchDescriptor<PendingEventRecord>(predicate: #Predicate { $0.teacherId == teacherID && $0.sessionId == sessionID }))
            // A detail response must never acknowledge pending/rejected events.
            guard localEvents.allSatisfy({ $0.syncState == SyncState.synced.rawValue }) else { return }
            if !localEvents.isEmpty {
                // Legacy callers without server evidence keep the conservative path.
                guard let recordedEventIDs else { return }
                guard Set(localEvents.map(\.id)).isSubset(of: recordedEventIDs) else {
                    throw TrackingError.remoteHistoryIncomplete
                }
                guard session.version != nil else { throw TrackingError.invalidStoredData }
            }
            let record: SessionRecord
            if let existing = try modelContext.fetch(FetchDescriptor<SessionRecord>(predicate: #Predicate { $0.id == sessionID })).first {
                guard existing.teacherId == teacherID else { throw TrackingError.invalidStoredData }
                if let version = existing.version {
                    guard let remote = session.version else { throw TrackingError.invalidStoredData }
                    if remote < version { return }
                }
                guard existing.captureMode == session.captureMode.rawValue,
                      existing.teachingContextId == session.teachingContextId else { throw TrackingError.invalidStoredData }
                record = existing
            } else {
                record = SessionRecord(id: sessionID, teacherID: teacherID, contextID: session.teachingContextId!, startedAt: session.startedAt)
                modelContext.insert(record)
            }
            record.captureMode = session.captureMode.rawValue; record.state = session.state.rawValue
            record.startedAt = session.startedAt; record.endedAt = session.endedAt; record.version = session.version
            if let context = session.teachingContext {
                record.teachingContextSnapshot = try JSONEncoder().encode(context)
            }
            for old in record.segments where !session.segments.contains(where: { $0.id == old.id }) { modelContext.delete(old) }
            for item in session.segments {
                if let old = record.segments.first(where: { $0.id == item.id }) {
                    old.startedAt = item.startedAt; old.endedAt = item.endedAt
                    old.activityDefinitionId = item.activity.id; old.activityName = item.activity.name
                } else {
                    let segmentID = item.id
                    guard try modelContext.fetchCount(FetchDescriptor<ActivitySegmentRecord>(predicate: #Predicate { $0.id == segmentID })) == 0 else {
                        throw TrackingError.invalidStoredData
                    }
                    let segment = ActivitySegmentRecord(id: item.id, sessionID: sessionID, activity: item.activity, startedAt: item.startedAt)
                    segment.endedAt = item.endedAt; modelContext.insert(segment); record.segments.append(segment)
                }
            }
            for old in record.pauses where !session.pauses.contains(where: { $0.startedAt == old.startedAt }) { modelContext.delete(old) }
            for item in session.pauses {
                if let old = record.pauses.first(where: { $0.startedAt == item.startedAt }) { old.endedAt = item.endedAt }
                else {
                    let pause = SessionPauseRecord(sessionID: sessionID, startedAt: item.startedAt)
                    pause.endedAt = item.endedAt; modelContext.insert(pause); record.pauses.append(pause)
                }
            }
        }
    }

    private func validateRemote(_ session: ActivitySession) throws {
        let closed = session.state == .completed || session.state == .cancelled
        guard session.teachingContextId != nil, session.startedAt.timeIntervalSince1970.isFinite,
              closed == (session.endedAt != nil), session.endedAt.map({ $0 > session.startedAt }) ?? true,
              Set(session.segments.map(\.id)).count == session.segments.count,
              session.segments.allSatisfy({ $0.sessionId == session.id }) else { throw TrackingError.invalidStoredData }
        let end = session.endedAt ?? .distantFuture
        let segments = session.segments.sorted { $0.startedAt < $1.startedAt }
        let pauses = session.pauses.sorted { $0.startedAt < $1.startedAt }
        guard segments.filter({ $0.endedAt == nil }).count <= (session.state == .started ? 1 : 0),
              pauses.filter({ $0.endedAt == nil }).count == (session.state == .paused ? 1 : 0) else { throw TrackingError.invalidStoredData }
        func validate(_ intervals: [(Date, Date?)]) throws {
            var previousEnd = session.startedAt
            for (start, finish) in intervals {
                let finish = finish ?? end
                guard start >= previousEnd, start >= session.startedAt, finish > start, finish <= end else { throw TrackingError.invalidStoredData }
                previousEnd = finish
            }
        }
        try validate(segments.map { ($0.startedAt, $0.endedAt) }); try validate(pauses.map { ($0.startedAt, $0.endedAt) })
        for segment in segments {
            for pause in pauses where max(segment.startedAt, pause.startedAt) < min(segment.endedAt ?? end, pause.endedAt ?? end) {
                throw TrackingError.invalidStoredData
            }
        }
    }

    private func preparedGroups(teacherID: UUID) throws -> [Set<UUID>] {
        let edits = try modelContext.fetch(FetchDescriptor<SessionEditDraftRecord>(predicate: #Predicate {
            $0.teacherId == teacherID && $0.status == "PREPARED"
        })).map { draft in
            guard let data = draft.preparedEventIDsData else { throw TrackingError.invalidStoredData }
            let ids = try JSONDecoder().decode([UUID].self, from: data)
            guard !ids.isEmpty, Set(ids).count == ids.count else { throw TrackingError.invalidStoredData }
            return Set(ids)
        }
        let retrospective = try modelContext.fetch(FetchDescriptor<RetrospectiveDraftRecord>(predicate: #Predicate {
            $0.teacherId == teacherID && $0.status == "PREPARED"
        })).map { record -> Set<UUID> in
            guard let data = record.eventIDsData else { throw TrackingError.invalidStoredData }
            let ids = try JSONDecoder().decode([UUID].self, from: data)
            guard !ids.isEmpty, Set(ids).count == ids.count else { throw TrackingError.invalidStoredData }
            return Set(ids)
        }
        return edits + retrospective
    }

    func nextBatch(teacherID: UUID) throws -> [PendingEvent] {
        let pending = try pendingEvents(teacherID: teacherID, limit: 50)
        let groups = try preparedGroups(teacherID: teacherID)
        for (index, event) in pending.enumerated() {
            guard let group = groups.first(where: { $0.contains(event.id) }) else { continue }
            // Send earlier ordinary events first; a prepared edit gets its own request.
            if index > 0 { return Array(pending.prefix(index)) }
            guard group.count <= 50 else { throw TrackingError.batchTooLarge }
            let batch = try pendingEvents(teacherID: teacherID, limit: Int.max).filter { group.contains($0.id) }
            guard Set(batch.map(\.id)) == group else { throw TrackingError.invalidStoredData }
            return batch
        }
        return pending
    }

    func pendingEvents(teacherID: UUID, limit: Int) throws -> [PendingEvent] {
        guard limit > 0 else { return [] }
        var descriptor = FetchDescriptor<PendingEventRecord>(
            predicate: #Predicate { $0.teacherId == teacherID && $0.syncState == "PENDING" },
            sortBy: [SortDescriptor(\.occurredAt), SortDescriptor(\.sequenceNumber)])
        descriptor.fetchLimit = limit
        return try modelContext.fetch(descriptor).map { record in
            let payload = try JSONDecoder().decode(ActivityEvent.self, from: record.payloadData)
            guard payload.contractName == record.eventType else { throw TrackingError.invalidStoredData }
            return PendingEvent(id: record.id, sessionId: record.sessionId, deviceId: record.deviceId,
                                sequenceNumber: record.sequenceNumber, occurredAt: record.occurredAt,
                                payload: payload, syncState: .pending, attemptCount: record.attemptCount,
                                lastAttemptAt: record.lastAttemptAt, lastError: record.lastError)
        }
    }

    func acknowledge(teacherID: UUID, sentIDs: Set<UUID>, accepted: Set<UUID>, ignored: Set<UUID>, rejected: Set<UUID>) throws {
        guard accepted.isDisjoint(with: ignored), accepted.isDisjoint(with: rejected), ignored.isDisjoint(with: rejected),
              accepted.union(ignored).union(rejected).isSubset(of: sentIDs) else {
            throw TrackingError.invalidAcknowledgement
        }
        try transaction {
            let records = try modelContext.fetch(FetchDescriptor<PendingEventRecord>(predicate: #Predicate { $0.teacherId == teacherID }))
                .filter { sentIDs.contains($0.id) }
            guard Set(records.map(\.id)) == sentIDs else { throw TrackingError.invalidAcknowledgement }
            let groups = try preparedGroups(teacherID: teacherID).filter { !$0.isDisjoint(with: sentIDs) }
            for group in groups {
                guard group.isSubset(of: sentIDs) else { throw TrackingError.invalidAcknowledgement }
            }
            for record in records {
                if let group = groups.first(where: { $0.contains(record.id) }) {
                    if !group.isDisjoint(with: rejected) {
                        record.syncState = SyncState.error.rawValue
                        record.lastError = "Prepared batch rejected by server"
                    } else if group.isSubset(of: accepted.union(ignored)) {
                        record.syncState = SyncState.synced.rawValue
                        record.lastError = nil
                    } else {
                        record.syncState = SyncState.pending.rawValue
                    }
                    continue
                }
                if accepted.contains(record.id) || ignored.contains(record.id) {
                    record.syncState = SyncState.synced.rawValue
                    record.lastError = nil
                } else if rejected.contains(record.id), record.syncState != SyncState.synced.rawValue {
                    record.syncState = SyncState.error.rawValue
                    record.lastError = "Rejected by server"
                } else if record.syncState == SyncState.syncing.rawValue {
                    record.syncState = SyncState.pending.rawValue
                }
                // Missing IDs remain unconfirmed and retryable. A 200 alone acknowledges nothing.
            }
        }
    }

    func beginAttempt(teacherID: UUID, eventIDs: Set<UUID>, at: Date) throws {
        try transaction {
            let records = try eventRecords(teacherID: teacherID, ids: eventIDs)
            guard records.allSatisfy({ $0.syncState == SyncState.pending.rawValue && $0.attemptCount < Int.max }) else {
                throw TrackingError.invalidTransition
            }
            for group in try preparedGroups(teacherID: teacherID) where !group.isDisjoint(with: eventIDs) {
                guard group.isSubset(of: eventIDs) else { throw TrackingError.invalidTransition }
            }
            let batchID = UUID()
            for record in records {
                record.syncState = SyncState.syncing.rawValue
                record.attemptCount += 1
                record.lastAttemptAt = at
                record.batchId = batchID
            }
        }
    }

    func finishAttempt(teacherID: UUID, eventIDs: Set<UUID>, functionalError: Bool) throws {
        try transaction {
            for record in try eventRecords(teacherID: teacherID, ids: eventIDs) where record.syncState == SyncState.syncing.rawValue {
                record.syncState = functionalError ? SyncState.error.rawValue : SyncState.pending.rawValue
                record.lastError = functionalError ? "Request requires review" : nil
            }
        }
    }

    func recoverInterruptedAttempts(teacherID: UUID) throws {
        try transaction {
            let records = try modelContext.fetch(FetchDescriptor<PendingEventRecord>(predicate: #Predicate {
                $0.teacherId == teacherID && $0.syncState == "SYNCING"
            }))
            for record in records { record.syncState = SyncState.pending.rawValue }
        }
    }

    private func eventRecords(teacherID: UUID, ids: Set<UUID>) throws -> [PendingEventRecord] {
        let records = try modelContext.fetch(FetchDescriptor<PendingEventRecord>(predicate: #Predicate { $0.teacherId == teacherID }))
            .filter { ids.contains($0.id) }
        guard Set(records.map(\.id)) == ids else { throw TrackingError.invalidAcknowledgement }
        return records
    }

    func transaction<T>(onRollback: () -> Void = {}, _ work: () throws -> T) throws -> T {
        modelContext.autosaveEnabled = false
        do {
            let result = try work()
            try modelContext.save()
            return result
        } catch {
            onRollback()
            modelContext.rollback()
            throw error
        }
    }

    func find(id: UUID, teacherID: UUID) throws -> SessionRecord {
        var descriptor = FetchDescriptor<SessionRecord>(predicate: #Predicate { $0.id == id && $0.teacherId == teacherID })
        descriptor.fetchLimit = 1
        guard let record = try modelContext.fetch(descriptor).first else { throw TrackingError.sessionNotFound }
        return record
    }

    func addSegment(id: UUID, activity: ActivityReference, record: SessionRecord, at: Date) throws {
        guard try modelContext.fetchCount(FetchDescriptor<ActivitySegmentRecord>(predicate: #Predicate { $0.id == id })) == 0 else {
            throw TrackingError.invalidTransition
        }
        let segment = ActivitySegmentRecord(id: id, sessionID: record.id, activity: activity, startedAt: at)
        modelContext.insert(segment)
        record.segments.append(segment)
    }

    private func closeSegments(_ record: SessionRecord, at: Date) throws {
        let open = record.segments.filter { $0.endedAt == nil }
        guard open.count <= 1 else { throw TrackingError.invalidStoredData }
        guard let segment = open.first else { return } // Imported legacy sessions may be unclassified.
        guard at > segment.startedAt else { throw TrackingError.invalidTimestamp }
        segment.endedAt = at
    }

    private func closePause(_ record: SessionRecord, at: Date) throws {
        let open = record.pauses.filter { $0.endedAt == nil }
        guard open.count == 1, let pause = open.first else { throw TrackingError.invalidStoredData }
        guard at > pause.startedAt else { throw TrackingError.invalidTimestamp }
        pause.endedAt = at
    }

    @discardableResult
    func append(_ event: ActivityEvent, to record: SessionRecord, at: Date) throws -> UUID {
        let states = try modelContext.fetch(FetchDescriptor<DeviceStateRecord>())
        guard states.count <= 1 else { throw TrackingError.invalidStoredData }
        let device: DeviceStateRecord
        if let existing = states.first { device = existing }
        else { device = DeviceStateRecord(); modelContext.insert(device) }
        guard device.nextSequenceNumber > 0, device.nextSequenceNumber < Int64.max else { throw TrackingError.sequenceExhausted }
        let event = try PendingEventRecord(teacherID: record.teacherId, sessionID: record.id,
                                          deviceID: device.deviceId, sequence: device.nextSequenceNumber, at: at, event: event)
        device.nextSequenceNumber += 1
        modelContext.insert(event)
        return event.id
    }

    private func domain(_ record: SessionRecord) throws -> ActivitySession {
        guard let mode = CaptureMode(rawValue: record.captureMode), let state = SessionState(rawValue: record.state) else {
            throw TrackingError.invalidStoredData
        }
        return ActivitySession(id: record.id, captureMode: mode, state: state, startedAt: record.startedAt,
            endedAt: record.endedAt,
            segments: record.segments.sorted { $0.startedAt < $1.startedAt }.map {
                .init(id: $0.id, sessionId: record.id, activity: .init(id: $0.activityDefinitionId, name: $0.activityName), startedAt: $0.startedAt, endedAt: $0.endedAt)
            },
            pauses: record.pauses.sorted { $0.startedAt < $1.startedAt }.map { .init(startedAt: $0.startedAt, endedAt: $0.endedAt) },
            version: record.version, teachingContextId: record.teachingContextId,
            teachingContext: try record.teachingContextSnapshot.map { try JSONDecoder().decode(TeachingContext.self, from: $0) })
    }
}

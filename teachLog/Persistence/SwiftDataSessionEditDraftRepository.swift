import Foundation
import SwiftData

extension SwiftDataTrackingRepository: SessionEditDraftRepository {
    /// Initial preparation after asynchronous validation. The comparison and
    /// preparation execute in one actor turn; another save cannot interleave.
    func prepareDraft(expectedDraft: SessionEditDraft, teacherID: UUID, at: Date) throws -> PreparedSessionEdit {
        guard let current = try loadDraft(sessionID: expectedDraft.original.id, teacherID: teacherID) else {
            throw SessionEditDraftError.draftNotFound
        }
        guard current.original == expectedDraft.original, current.periods == expectedDraft.periods,
              current.startedAt == expectedDraft.startedAt, current.endedAt == expectedDraft.endedAt else {
            throw SessionEditDraftError.staleDraft
        }
        return try prepareDraft(sessionID: expectedDraft.original.id, teacherID: teacherID, at: at)
    }

    func finishPreparedDraft(sessionID: UUID, teacherID: UUID, receipt: PreparedSessionEdit) throws {
        try transaction {
            guard let record = try draftRecord(sessionID: sessionID, teacherID: teacherID) else { return }
            guard record.status == "PREPARED", record.batchId == receipt.batchID else {
                throw SessionEditDraftError.stalePreparation
            }
            guard let data = record.preparedEventIDsData else { throw TrackingError.invalidStoredData }
            let ids = try JSONDecoder().decode([UUID].self, from: data)
            guard !ids.isEmpty, Set(ids).count == ids.count else { throw TrackingError.invalidStoredData }
            guard ids == receipt.eventIDs else { throw SessionEditDraftError.stalePreparation }
            let records = try modelContext.fetch(FetchDescriptor<PendingEventRecord>(predicate: #Predicate {
                $0.teacherId == teacherID && $0.sessionId == sessionID
            })).filter { ids.contains($0.id) }
            guard Set(records.map(\.id)) == Set(ids) else { throw TrackingError.invalidStoredData }
            guard records.allSatisfy({ $0.syncState == SyncState.synced.rawValue }) else {
                throw SessionEditDraftError.preparationNotConfirmed
            }
            // Keep the immutable outbox and the edited session. Only the confirmed
            // working draft and its child periods are no longer needed.
            modelContext.delete(record)
        }
    }

    func prepareDraft(sessionID: UUID, teacherID: UUID, at: Date) throws -> PreparedSessionEdit {
        guard let record = try draftRecord(sessionID: sessionID, teacherID: teacherID) else {
            throw SessionEditDraftError.draftNotFound
        }
        // Return the original receipt even after ACK or a relaunch. Never reserve
        // new sequences or rewrite timestamps when the user repeats this action.
        if record.status == "PREPARED" {
            guard let batchID = record.batchId, let data = record.preparedEventIDsData else { throw TrackingError.invalidStoredData }
            let ids = try JSONDecoder().decode([UUID].self, from: data)
            guard !ids.isEmpty, Set(ids).count == ids.count else { throw TrackingError.invalidStoredData }
            let stored = try modelContext.fetch(FetchDescriptor<PendingEventRecord>(predicate: #Predicate {
                $0.teacherId == teacherID && $0.sessionId == sessionID
            }))
            guard Set(ids).isSubset(of: Set(stored.map(\.id))) else { throw TrackingError.invalidStoredData }
            return PreparedSessionEdit(batchID: batchID, eventIDs: ids)
        }
        guard let draft = try loadDraft(sessionID: sessionID, teacherID: teacherID) else { throw TrackingError.invalidStoredData }
        guard try session(id: sessionID, teacherID: teacherID) == draft.original else { throw SessionEditDraftError.staleSession }
        guard at.timeIntervalSince1970.isFinite, at >= record.endedAt else { throw TrackingError.invalidTimestamp }
        let prior = try modelContext.fetch(FetchDescriptor<PendingEventRecord>(predicate: #Predicate {
            $0.teacherId == teacherID && $0.sessionId == sessionID
        }))
        guard prior.allSatisfy({ $0.occurredAt <= at }) else { throw TrackingError.invalidTimestamp }
        if draft.startedAt != draft.original.startedAt || draft.endedAt != draft.original.endedAt {
            let local = try recentSessions(teacherID: teacherID, limit: Int.max)
            guard try SessionConflictDetector.conflicts(startedAt: draft.startedAt, endedAt: draft.endedAt,
                excluding: sessionID, sessions: local).isEmpty else { throw SessionConflictError.overlap }
        }
        let plan = try SessionEditPlan(draft: draft)
        guard plan.events.count <= 50 else { throw TrackingError.batchTooLarge }
        let session = try find(id: sessionID, teacherID: teacherID)
        let storedSegments = try modelContext.fetch(FetchDescriptor<ActivitySegmentRecord>(predicate: #Predicate { $0.sessionId == sessionID }))
        let originalSegments = Dictionary(uniqueKeysWithValues: draft.original.segments.map { ($0.id, $0) })
        let updatedAt = record.updatedAt
        let originalBatchID = record.batchId, originalEventIDsData = record.preparedEventIDsData
        // SwiftData rollback can leave changed values cached on relationship
        // models. Restore their value snapshot as well as rolling back the store.
        return try transaction(onRollback: {
            for old in storedSegments {
                guard let original = originalSegments[old.id] else { continue }
                old.activityDefinitionId = original.activity.id; old.activityName = original.activity.name
                old.startedAt = original.startedAt; old.endedAt = original.endedAt
            }
            session.startedAt = draft.original.startedAt; session.endedAt = draft.original.endedAt
            session.segments = storedSegments
            record.status = "DRAFT"; record.batchId = originalBatchID
            record.preparedEventIDsData = originalEventIDsData; record.updatedAt = updatedAt
        }) {
            session.startedAt = draft.startedAt; session.endedAt = draft.endedAt
            let targetIDs = Set(plan.segments.map(\.id))
            for old in storedSegments where !targetIDs.contains(old.id) { modelContext.delete(old) }
            for segment in plan.segments {
                if let old = storedSegments.first(where: { $0.id == segment.id }) {
                    old.activityDefinitionId = segment.activity.id; old.activityName = segment.activity.name
                    old.startedAt = segment.startedAt; old.endedAt = segment.endedAt
                } else {
                    try addSegment(id: segment.id, activity: segment.activity, record: session, at: segment.startedAt)
                    session.segments.first(where: { $0.id == segment.id })?.endedAt = segment.endedAt
                }
            }
            let ids = try plan.events.map { try append($0, to: session, at: at) }
            let batchID = UUID()
            record.preparedEventIDsData = try JSONEncoder().encode(ids)
            record.batchId = batchID; record.status = "PREPARED"; record.updatedAt = at
            return PreparedSessionEdit(batchID: batchID, eventIDs: ids)
        }
    }

    private func draftRecord(sessionID: UUID, teacherID: UUID) throws -> SessionEditDraftRecord? {
        let key = teacherID.uuidString + ":" + sessionID.uuidString
        return try modelContext.fetch(FetchDescriptor<SessionEditDraftRecord>(predicate: #Predicate { $0.key == key })).first
    }

    func saveDraft(_ draft: SessionEditDraft, teacherID: UUID) throws {
        do {
            guard try session(id: draft.original.id, teacherID: teacherID) == draft.original else {
                throw SessionEditDraftError.staleSession
            }
            let validated = try SessionEditDraft(restoring: draft.original, periods: draft.periods, startedAt: draft.startedAt, endedAt: draft.endedAt)
            let end = validated.endedAt
            let data = try JSONEncoder().encode(validated.original)
            let record: SessionEditDraftRecord
            if let existing = try draftRecord(sessionID: draft.original.id, teacherID: teacherID) {
                guard existing.status == "DRAFT" else { throw SessionEditDraftError.draftAlreadyPrepared }
                record = existing
            } else {
                record = SessionEditDraftRecord(key: teacherID.uuidString + ":" + draft.original.id.uuidString,
                    draft: validated, teacherID: teacherID, originalData: data, endedAt: end)
                modelContext.insert(record)
            }
            record.originalData = data; record.startedAt = validated.startedAt
            record.endedAt = end; record.updatedAt = Date()
            for old in record.periods where !validated.periods.contains(where: { $0.id == old.id }) { modelContext.delete(old) }
            for period in validated.periods {
                if let old = record.periods.first(where: { $0.id == period.id }) {
                    old.activityId = period.activity?.id; old.activityName = period.activity?.name
                    old.startedAt = period.startedAt; old.endedAt = period.endedAt
                } else {
                    let item = DraftActivityPeriodRecord(key: record.key + ":" + period.id.uuidString,
                        period: period, sessionID: draft.original.id)
                    modelContext.insert(item); record.periods.append(item)
                }
            }
            try modelContext.save()
        } catch { modelContext.rollback(); throw error }
    }

    func loadDraft(sessionID: UUID, teacherID: UUID) throws -> SessionEditDraft? {
        guard let record = try draftRecord(sessionID: sessionID, teacherID: teacherID) else { return nil }
        guard record.status == "DRAFT" else { throw SessionEditDraftError.draftAlreadyPrepared }
        let original = try JSONDecoder().decode(ActivitySession.self, from: record.originalData)
        guard original.id == sessionID, record.teacherId == teacherID else { throw TrackingError.invalidStoredData }
        let periods = try record.periods.map { item -> DraftActivityPeriod in
            guard item.sessionId == sessionID else { throw TrackingError.invalidStoredData }
            return .init(id: item.id, activity: item.activityId.map { .init(id: $0, name: item.activityName) },
                startedAt: item.startedAt, endedAt: item.endedAt)
        }
        return try SessionEditDraft(restoring: original, periods: periods, startedAt: record.startedAt, endedAt: record.endedAt)
    }

    func discardDraft(sessionID: UUID, teacherID: UUID) throws {
        do {
            guard let record = try draftRecord(sessionID: sessionID, teacherID: teacherID) else { return }
            guard record.status == "DRAFT" else { throw SessionEditDraftError.draftAlreadyPrepared }
            modelContext.delete(record)
            try modelContext.save()
        } catch { modelContext.rollback(); throw error }
    }
}

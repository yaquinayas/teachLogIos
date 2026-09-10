import Foundation
import SwiftData

extension SwiftDataTrackingRepository: RetrospectiveDraftStoring {
    private func retrospectiveRecord(id: UUID, teacherID: UUID) throws -> RetrospectiveDraftRecord? {
        try modelContext.fetch(FetchDescriptor<RetrospectiveDraftRecord>(predicate: #Predicate {
            $0.id == id && $0.teacherId == teacherID
        })).first
    }
    func retrospectiveDraft(teacherID: UUID) throws -> RetrospectiveDraft? {
        guard let record = try modelContext.fetch(FetchDescriptor<RetrospectiveDraftRecord>(predicate: #Predicate {
            $0.teacherId == teacherID && $0.status == "DRAFT"
        })).first else { return nil }
        return try restoreRetrospective(record)
    }
    private func restoreRetrospective(_ record: RetrospectiveDraftRecord) throws -> RetrospectiveDraft {
        let context = try JSONDecoder().decode(TeachingContext.self, from: record.contextData)
        let periods = try record.periods.map { try JSONDecoder().decode(DraftActivityPeriod.self, from: $0.data) }
            .sorted { $0.startedAt < $1.startedAt }
        return try RetrospectiveDraft(restoring: record.id, context: context, timeZoneID: record.timeZoneID,
                                      startedAt: record.startedAt, periods: periods)
    }
    func saveRetrospective(_ draft: RetrospectiveDraft, teacherID: UUID) throws {
        try draft.validate(now: Date())
        try transaction {
            let record: RetrospectiveDraftRecord
            if let existing = try retrospectiveRecord(id: draft.id, teacherID: teacherID) {
                guard existing.status == "DRAFT" else { throw RetrospectiveError.prepared }
                record = existing
            } else {
                record = RetrospectiveDraftRecord(draft: draft, teacherID: teacherID, contextData: try JSONEncoder().encode(draft.context))
                modelContext.insert(record)
            }
            guard record.startedAt == draft.startedAt, record.timeZoneID == draft.timeZoneID,
                  try JSONDecoder().decode(TeachingContext.self, from: record.contextData) == draft.context else {
                throw TrackingError.invalidStoredData
            }
            for old in record.periods where !draft.periods.contains(where: { $0.id == old.id }) { modelContext.delete(old) }
            for period in draft.periods {
                let data = try JSONEncoder().encode(period)
                if let old = record.periods.first(where: { $0.id == period.id }) { old.data = data }
                else { let item = RetrospectivePeriodRecord(period: period, data: data); modelContext.insert(item); record.periods.append(item) }
            }
        }
    }
    func discardRetrospective(id: UUID, teacherID: UUID) throws {
        try transaction {
            guard let record = try retrospectiveRecord(id: id, teacherID: teacherID) else { return }
            guard record.status == "DRAFT" else { throw RetrospectiveError.prepared }
            modelContext.delete(record)
        }
    }
    func prepareRetrospective(_ draft: RetrospectiveDraft, teacherID: UUID, at: Date) throws -> PreparedSessionEdit {
        guard let record = try retrospectiveRecord(id: draft.id, teacherID: teacherID) else { throw SessionEditDraftError.draftNotFound }
        if record.status == "PREPARED" {
            guard let batchID = record.batchId, let data = record.eventIDsData else { throw TrackingError.invalidStoredData }
            let ids = try JSONDecoder().decode([UUID].self, from: data)
            guard !ids.isEmpty, Set(ids).count == ids.count else { throw TrackingError.invalidStoredData }
            let sessionID = draft.id
            let events = try modelContext.fetch(FetchDescriptor<PendingEventRecord>(predicate: #Predicate {
                $0.teacherId == teacherID && $0.sessionId == sessionID
            }))
            guard Set(ids).isSubset(of: Set(events.map(\.id))) else { throw TrackingError.invalidStoredData }
            return .init(batchID: batchID, eventIDs: ids)
        }
        guard record.status == "DRAFT" else { throw TrackingError.invalidStoredData }
        let stored = try restoreRetrospective(record)
        guard stored.periods == draft.periods, stored.context == draft.context, stored.startedAt == draft.startedAt,
              stored.timeZoneID == draft.timeZoneID else { throw SessionEditDraftError.staleDraft }
        try draft.validate(now: at)
        guard draft.periods.count + 2 <= 50 else { throw TrackingError.batchTooLarge }
        guard try SessionConflictDetector.conflicts(startedAt: draft.startedAt, endedAt: draft.endedAt, excluding: nil,
            sessions: recentSessions(teacherID: teacherID, limit: Int.max)).isEmpty else { throw SessionConflictError.overlap }
        let originalBatch = record.batchId, originalIDs = record.eventIDsData
        return try transaction(onRollback: {
            record.status = "DRAFT"; record.batchId = originalBatch; record.eventIDsData = originalIDs
        }) {
            let session = SessionRecord(id: draft.id, teacherID: teacherID, contextID: draft.context.id, startedAt: draft.startedAt)
            session.captureMode = CaptureMode.retrospective.rawValue
            session.state = SessionState.completed.rawValue; session.endedAt = draft.endedAt
            session.teachingContextSnapshot = try JSONEncoder().encode(draft.context)
            modelContext.insert(session)
            var ids = [try append(.sessionStarted(captureMode: .retrospective, teachingContextId: draft.context.id), to: session, at: draft.startedAt)]
            for period in draft.periods {
                guard let activity = period.activity else { throw RetrospectiveError.noActivities }
                try addSegment(id: period.id, activity: activity, record: session, at: period.startedAt)
                session.segments.first(where: { $0.id == period.id })?.endedAt = period.endedAt
                ids.append(try append(.activityStarted(segmentId: period.id, activityDefinitionId: activity.id), to: session, at: period.startedAt))
            }
            ids.append(try append(.sessionCompleted, to: session, at: draft.endedAt))
            let receipt = PreparedSessionEdit(batchID: UUID(), eventIDs: ids)
            record.batchId = receipt.batchID; record.eventIDsData = try JSONEncoder().encode(ids); record.status = "PREPARED"
            return receipt
        }
    }
}

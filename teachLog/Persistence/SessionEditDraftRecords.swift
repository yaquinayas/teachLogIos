import Foundation
import SwiftData

@Model final class SessionEditDraftRecord {
    @Attribute(.unique) var key: String
    var sessionId: UUID
    var teacherId: UUID
    var startedAt: Date
    var endedAt: Date
    var originalData: Data
    var status: String
    var batchId: UUID?
    var preparedEventIDsData: Data?
    var lastError: String?
    var updatedAt: Date
    @Relationship(deleteRule: .cascade, inverse: \DraftActivityPeriodRecord.draft)
    var periods: [DraftActivityPeriodRecord] = []

    init(key: String, draft: SessionEditDraft, teacherID: UUID, originalData: Data, endedAt: Date) {
        self.key = key; sessionId = draft.original.id; teacherId = teacherID
        startedAt = draft.original.startedAt; self.endedAt = endedAt
        self.originalData = originalData; status = "DRAFT"; updatedAt = Date()
    }
}

@Model final class DraftActivityPeriodRecord {
    @Attribute(.unique) var key: String
    var id: UUID
    var sessionId: UUID
    var activityId: UUID?
    var activityName: String?
    var startedAt: Date
    var endedAt: Date
    var draft: SessionEditDraftRecord?

    init(key: String, period: DraftActivityPeriod, sessionID: UUID) {
        self.key = key; id = period.id; sessionId = sessionID
        activityId = period.activity?.id; activityName = period.activity?.name
        startedAt = period.startedAt; endedAt = period.endedAt
    }
}

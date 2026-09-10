import Foundation
import SwiftData

@Model final class RetrospectiveDraftRecord {
    @Attribute(.unique) var id: UUID
    var teacherId: UUID
    var contextData: Data
    var timeZoneID: String
    var startedAt: Date
    var status: String
    var batchId: UUID?
    var eventIDsData: Data?
    @Relationship(deleteRule: .cascade, inverse: \RetrospectivePeriodRecord.draft)
    var periods: [RetrospectivePeriodRecord] = []
    init(draft: RetrospectiveDraft, teacherID: UUID, contextData: Data) {
        id = draft.id; teacherId = teacherID; self.contextData = contextData
        timeZoneID = draft.timeZoneID; startedAt = draft.startedAt; status = "DRAFT"
    }
}
@Model final class RetrospectivePeriodRecord {
    @Attribute(.unique) var id: UUID
    var data: Data
    var draft: RetrospectiveDraftRecord?
    init(period: DraftActivityPeriod, data: Data) { id = period.id; self.data = data }
}

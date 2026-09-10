import Foundation

/// Uses the catalog previously fetched for this owner and context, including offline.
/// This validates selection availability, not remote acknowledgement or conflicts.
public struct DefaultSessionEditActivityValidator: SessionEditActivityValidator {
    private let cache: any CatalogCache

    public init(cache: any CatalogCache) { self.cache = cache }

    public func validate(_ draft: SessionEditDraft, teacherID: UUID) async throws {
        guard let contextID = draft.original.teachingContextId else { throw SessionEditActivityError.missingTeachingContext }
        let plan = try SessionEditPlan(draft: draft)
        var validated: Set<UUID> = []
        for event in plan.events {
            guard case .activityEdited(_, let activityID, _, _) = event,
                  validated.insert(activityID).inserted else { continue }
            guard let activity = try await cache.activity(id: activityID, teacherID: teacherID, contextID: contextID),
                  activity.id == activityID, activity.teachingContextId == contextID, activity.isActive else {
                throw SessionEditActivityError.unavailableActivity(activityID)
            }
        }
    }
}

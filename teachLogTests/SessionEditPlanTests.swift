import Foundation
import Testing
@testable import teachLog

struct SessionEditPlanTests {
    private func date(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds * 10) }
    private let activity = ActivityReference(id: UUID(), name: "Preparación")
    private func original(two: Bool = false) -> ActivitySession {
        let id = UUID()
        let first = ActivitySegment(id: UUID(), sessionId: id, activity: activity, startedAt: date(0), endedAt: date(two ? 50 : 100))
        let second = ActivitySegment(id: UUID(), sessionId: id, activity: activity, startedAt: date(50), endedAt: date(100))
        return .init(id: id, captureMode: .live, state: .completed, startedAt: date(0), endedAt: date(100),
            segments: two ? [first, second] : [first], pauses: [], version: 1, teachingContextId: UUID(), teachingContext: nil)
    }
    private func period(_ id: UUID, _ start: Double, _ end: Double) -> DraftActivityPeriod {
        .init(id: id, activity: activity, startedAt: date(start), endedAt: date(end))
    }

    private func assertValidPrefixes(_ plan: SessionEditPlan, original: ActivitySession) throws {
        var current = Dictionary(uniqueKeysWithValues: original.segments.map {
            ($0.id, DraftActivityPeriod(id: $0.id, activity: $0.activity, startedAt: $0.startedAt, endedAt: $0.endedAt!))
        })
        for event in plan.events {
            switch event {
            case .activityDeleted(let id): current.removeValue(forKey: id)
            case .activityEdited(let id, let activityID, let start, let end):
                current[id] = .init(id: id, activity: .init(id: activityID, name: nil), startedAt: start, endedAt: end)
            default: Issue.record("Unexpected event in fixed-range edit")
            }
            try SessionEditValidator.validate(startedAt: original.startedAt, endedAt: original.endedAt!,
                periods: Array(current.values), pauses: original.pauses, requiresCompleteClassification: false)
        }
        #expect(Set(current.keys) == Set(plan.segments.map(\.id)))
    }

    @Test func splitShrinksOriginalBeforeInsertingNewActivity() throws {
        let session = original()
        var draft = try SessionEditDraft(session: session)
        var distribution = try draft.distribution(periodID: session.segments[0].id)
        try distribution.reduceLast(endingAt: date(40))
        try distribution.append(activity: activity)
        try draft.confirm(distribution)
        let plan = try SessionEditPlan(draft: draft)
        #expect(plan.events.count == 2)
        #expect(plan.events[0] == .activityEdited(segmentId: session.segments[0].id, activityDefinitionId: activity.id, startedAt: date(0), endedAt: date(40)))
        try assertValidPrefixes(plan, original: session)
    }

    @Test func dependencyOverridesChronologicalTargetOrder() throws {
        let session = original(two: true)
        let first = session.segments[0].id, second = session.segments[1].id
        let draft = try SessionEditDraft(restoring: session, periods: [period(first, 0, 70), period(second, 70, 100)])
        let plan = try SessionEditPlan(draft: draft)
        #expect(plan.events.first == .activityEdited(segmentId: second, activityDefinitionId: activity.id, startedAt: date(70), endedAt: date(100)))
        try assertValidPrefixes(plan, original: session)
    }

    @Test func deletesBeforeExpandingRemainingSegment() throws {
        let session = original(two: true)
        let draft = try SessionEditDraft(restoring: session, periods: [period(session.segments[0].id, 0, 100)])
        let plan = try SessionEditPlan(draft: draft)
        #expect(plan.events.first == .activityDeleted(segmentId: session.segments[1].id))
        try assertValidPrefixes(plan, original: session)
    }

    @Test func cyclicMovesAreRejectedWithoutDeletingIdentities() throws {
        let session = original(two: true)
        let draft = try SessionEditDraft(restoring: session,
            periods: [period(session.segments[1].id, 0, 50), period(session.segments[0].id, 50, 100)])
        #expect(throws: SessionEditPlanError.unsafeEventOrder) { try SessionEditPlan(draft: draft) }
    }

    @Test func unchangedDraftGeneratesNoEvents() throws {
        let draft = try SessionEditDraft(session: original())
        #expect(throws: SessionEditPlanError.noChanges) { try SessionEditPlan(draft: draft) }
    }

    @Test func unclassifiedTimeDoesNotBecomeAnActivitySegment() throws {
        let session = original()
        let draft = try SessionEditDraft(restoring: session, periods: [
            period(session.segments[0].id, 0, 50),
            .init(id: UUID(), activity: nil, startedAt: date(50), endedAt: date(100))])
        let plan = try SessionEditPlan(draft: draft)
        #expect(plan.segments.count == 1)
        #expect(plan.events.count == 1)
        try assertValidPrefixes(plan, original: session)
    }
}

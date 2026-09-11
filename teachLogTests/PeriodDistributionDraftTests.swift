import Foundation
import Testing
@testable import teachLog

struct PeriodDistributionDraftTests {
    private let first = ActivityReference(id: UUID(), name: "Preparación")
    private let second = ActivityReference(id: UUID(), name: "Evaluación")
    private func date(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }
    private func source(classified: Bool = true) -> DraftActivityPeriod {
        .init(id: UUID(), activity: classified ? first : nil, startedAt: date(0), endedAt: date(600))
    }

    @Test func splitsContiguouslyAndPreservesOriginalIdentity() throws {
        let original = source()
        var draft = try PeriodDistributionDraft(period: original)
        try draft.reduceLast(endingAt: date(240))
        #expect(draft.remainingDuration == 360)
        #expect(throws: DraftValidationError.unclassifiedTime) { try draft.confirmedPeriods() }
        try draft.append(activity: second)
        let result = try draft.confirmedPeriods()
        #expect(result.count == 2)
        #expect(result[0].id == original.id)
        #expect(result[1].id != original.id)
        #expect(result[0].endedAt == result[1].startedAt)
        #expect(result[1].activity == second)
        #expect(result[1].endedAt == original.endedAt)
        #expect(draft.remainingDuration == 0)
        #expect(draft.original == original)
    }

    @Test func confirmsThirtyMinutesAsThreeTenMinuteActivities() throws {
        let original = DraftActivityPeriod(
            id: UUID(), activity: first, startedAt: date(0), endedAt: date(1_800)
        )
        var draft = try PeriodDistributionDraft(period: original)
        try draft.reduceLast(endingAt: date(600))
        try draft.appendUnclassified()
        draft.assignLastActivity(second)
        try draft.reduceLast(endingAt: date(1_200))
        try draft.appendUnclassified()
        draft.assignLastActivity(first)

        let periods = try draft.confirmedPeriods()
        #expect(periods.count == 3)
        #expect(periods.map { $0.endedAt.timeIntervalSince($0.startedAt) } == [600, 600, 600])
        #expect(draft.remainingDuration == 0)
    }

    @Test func removingLastRestoresAllRemainingTimeAndUnlocksPredecessor() throws {
        var draft = try PeriodDistributionDraft(period: source())
        try draft.reduceLast(endingAt: date(180))
        try draft.append(activity: second)
        try draft.reduceLast(endingAt: date(360))
        try draft.append(activity: first)
        try draft.reduceLast(endingAt: date(480))
        let firstPeriod = draft.periods[0], secondID = draft.periods[1].id
        try draft.removeLast()
        #expect(draft.periods[0] == firstPeriod)
        #expect(draft.periods[1].id == secondID)
        #expect(draft.periods[1].endedAt == date(600))
        try draft.removeLast()
        #expect(try draft.confirmedPeriods() == [draft.original])
    }

    @Test func appendingCreatesUnclassifiedCardUntilActivityIsSelected() throws {
        var draft = try PeriodDistributionDraft(period: source())
        try draft.reduceLast(endingAt: date(300))
        try draft.appendUnclassified()
        #expect(draft.periods.count == 2)
        #expect(draft.periods[1].activity == nil)
        #expect(draft.periods[1].startedAt == date(300))
        #expect(draft.periods[1].endedAt == date(600))
        #expect(throws: DraftValidationError.unclassifiedPeriod) { try draft.confirmedPeriods() }
        draft.assignLastActivity(second)
        #expect(try draft.confirmedPeriods().count == 2)
    }

    @Test func lastEndCanBeExpandedAgainUpToOriginalEnd() throws {
        var draft = try PeriodDistributionDraft(period: source())
        try draft.reduceLast(endingAt: date(300))
        try draft.reduceLast(endingAt: date(480))
        #expect(draft.periods[0].endedAt == date(480))
        #expect(draft.remainingDuration == 120)
        try draft.reduceLast(endingAt: date(600))
        #expect(draft.periods[0].endedAt == date(600))
        #expect(draft.remainingDuration == 0)
    }

    @Test func unclassifiedSourceMustBeAssignedBeforeConfirmation() throws {
        var draft = try PeriodDistributionDraft(period: source(classified: false))
        #expect(throws: DraftValidationError.unclassifiedPeriod) { try draft.confirmedPeriods() }
        draft.assignLastActivity(second)
        #expect(try draft.confirmedPeriods().first?.activity == second)
        #expect(draft.original.activity == nil)
    }

    @Test func rejectedOperationsLeaveDraftUnchanged() throws {
        var draft = try PeriodDistributionDraft(period: source())
        let before = draft.periods
        #expect(throws: PeriodDistributionError.noRemainingTime) { try draft.append(activity: second) }
        #expect(throws: PeriodDistributionError.cannotRemoveOnlyPeriod) { try draft.removeLast() }
        for end in [Double.nan, .infinity, -1, 0, 601] {
            #expect(throws: DraftValidationError.invalidPeriodRange) { try draft.reduceLast(endingAt: date(end)) }
        }
        #expect(draft.periods == before)
    }

    @Test func cancellingWorkingCopyDoesNotChangeParentDraft() throws {
        let parent = try PeriodDistributionDraft(period: source())
        var workingCopy = parent
        try workingCopy.reduceLast(endingAt: date(300))
        try workingCopy.append(activity: second)
        #expect(parent.periods == [parent.original])
        #expect(try parent.confirmedPeriods() == [parent.original])
        #expect(workingCopy.periods.count == 2)
    }

    @Test func onlyLastActivityCanBeReassigned() throws {
        var draft = try PeriodDistributionDraft(period: source())
        try draft.reduceLast(endingAt: date(300))
        try draft.append(activity: first)
        let locked = draft.periods[0]
        draft.assignLastActivity(second)
        #expect(draft.periods[0] == locked)
        #expect(draft.periods[1].activity == second)
    }

    @Test func splitRequiresAtLeastOneMinuteForEachActivity() throws {
        var draft = try PeriodDistributionDraft(period: source())
        #expect(throws: PeriodDistributionError.minimumSplitDuration) {
            try draft.reduceLast(endingAt: date(59))
        }
        #expect(throws: PeriodDistributionError.minimumSplitDuration) {
            try draft.reduceLast(endingAt: date(541))
        }
        try draft.reduceLast(endingAt: date(60))
        #expect(draft.remainingDuration == 540)
    }
}

import Foundation
import Testing
@testable import teachLog

struct SessionEditDraftTests {
    private func date(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds * 10) }
    private let activity = ActivityReference(id: UUID(), name: "Preparación")
    private func session(classified: Bool = true, state: SessionState = .completed,
                         pauseStart: Double = 40, pauseEnd: Double = 60) -> ActivitySession {
        let id = UUID()
        return .init(id: id, captureMode: .live, state: state, startedAt: date(0), endedAt: date(100),
            segments: classified ? [.init(id: UUID(), sessionId: id, activity: activity, startedAt: date(10), endedAt: date(30))] : [],
            pauses: [.init(startedAt: date(pauseStart), endedAt: date(pauseEnd))], version: 5,
            teachingContextId: UUID(), teachingContext: nil)
    }

    @Test func rangeChangePreservesClassificationAndCreatesOnlyUnclassifiedEdges() throws {
        let original = session()
        var draft = try SessionEditDraft(session: original)
        let classified = draft.periods.filter { $0.activity != nil }
        try draft.changeRange(startedAt: date(-10), endedAt: date(120))
        #expect(draft.startedAt == date(-10) && draft.endedAt == date(120))
        #expect(draft.periods.filter { $0.activity != nil } == classified)
        #expect(draft.periods.first?.activity == nil && draft.periods.last?.activity == nil)
        #expect(draft.original == original)
        var distribution = try draft.distribution(periodID: draft.periods.last!.id)
        distribution.assignLastActivity(activity)
        try draft.confirm(distribution)
        #expect(draft.periods.last?.endedAt == date(120))
    }

    @Test func rangeTrimRejectsClippingAndLeavesDraftUnchanged() throws {
        var draft = try SessionEditDraft(session: session())
        try draft.changeRange(startedAt: date(10), endedAt: date(60))
        let periods = draft.periods
        #expect(draft.periods.first?.startedAt == date(10))
        #expect(throws: DraftValidationError.periodOutsideSession) {
            try draft.changeRange(startedAt: date(11), endedAt: date(60))
        }
        #expect(throws: DraftValidationError.pauseOutsideSession) {
            try draft.changeRange(startedAt: date(10), endedAt: date(59))
        }
        #expect(draft.periods == periods)
        #expect(draft.startedAt == date(10) && draft.endedAt == date(60))
    }

    @Test func rangeChangeInvalidatesDistributionOfTrimmedGap() throws {
        var draft = try SessionEditDraft(session: session())
        var distribution = try draft.distribution(periodID: draft.periods[0].id)
        distribution.assignLastActivity(activity)
        try draft.changeRange(startedAt: date(5), endedAt: date(100))
        #expect(throws: SessionEditDraftError.staleDistribution) { try draft.confirm(distribution) }
        #expect(draft.periods[0].activity == nil)
    }

    @Test func fillsOnlyActiveGapsAndPreservesHistoricalIdentity() throws {
        let original = session()
        let draft = try SessionEditDraft(session: original)
        #expect(draft.periods.map(\.startedAt) == [date(0), date(10), date(30), date(60)])
        #expect(draft.periods.map(\.endedAt) == [date(10), date(30), date(40), date(100)])
        #expect(draft.periods[1].id == original.segments[0].id)
        #expect(draft.periods.filter { $0.activity == nil }.count == 3)
        #expect(draft.original == original)
    }

    @Test func confirmingOneGapPreservesOtherGapsAndPauses() throws {
        let original = session()
        var draft = try SessionEditDraft(session: original)
        let before = draft.periods
        var distribution = try draft.distribution(periodID: before[3].id)
        distribution.assignLastActivity(activity)
        try distribution.reduceLast(endingAt: date(80))
        try distribution.append(activity: .init(id: UUID(), name: "Evaluación"))
        try draft.confirm(distribution)
        #expect(Array(draft.periods.prefix(3)) == Array(before.prefix(3)))
        #expect(draft.periods[3].endedAt == draft.periods[4].startedAt)
        #expect(draft.periods[4].endedAt == date(100))
        #expect(draft.original == original)
    }

    @Test func incompleteOrStaleConfirmationDoesNotMutateParent() throws {
        var draft = try SessionEditDraft(session: session())
        let originalPeriods = draft.periods
        var distribution = try draft.distribution(periodID: draft.periods[1].id)
        try distribution.reduceLast(endingAt: date(20))
        #expect(throws: DraftValidationError.unclassifiedTime) { try draft.confirm(distribution) }
        #expect(draft.periods == originalPeriods)
        try distribution.append(activity: activity)
        try draft.confirm(distribution)
        let confirmed = draft.periods
        #expect(throws: SessionEditDraftError.staleDistribution) { try draft.confirm(distribution) }
        #expect(draft.periods == confirmed)
    }

    @Test func unclassifiedSessionIsSplitAtPauses() throws {
        let draft = try SessionEditDraft(session: session(classified: false))
        #expect(draft.periods.count == 2)
        #expect(draft.periods.allSatisfy { $0.activity == nil })
        #expect(draft.periods[0].endedAt == date(40))
        #expect(draft.periods[1].startedAt == date(60))
    }

    @Test func rejectsPauseCrossingAndUnknownPeriod() throws {
        #expect(throws: DraftValidationError.periodOverlapsPause) {
            try SessionEditDraft(session: session(pauseStart: 20, pauseEnd: 60))
        }
        let draft = try SessionEditDraft(session: session())
        #expect(throws: SessionEditDraftError.periodNotFound) { try draft.distribution(periodID: UUID()) }
    }

    @Test(arguments: [SessionState.started, .paused, .cancelled])
    func editingIsLimitedToCompletedSessions(_ state: SessionState) {
        #expect(throws: SessionEditDraftError.sessionNotCompleted) { try SessionEditDraft(session: session(state: state)) }
    }
}

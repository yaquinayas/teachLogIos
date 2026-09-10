import Foundation
import Testing
@testable import teachLog

struct SessionEditValidatorTests {
    private func historicalSession(state: SessionState = .completed, segmentEnd: Double? = 40,
                                   foreignSegment: Bool = false, originalEnd: Double? = 100) -> ActivitySession {
        let id = UUID()
        return .init(id: id, captureMode: .live, state: state,
                     startedAt: date(0), endedAt: originalEnd.map(date),
                     segments: [.init(id: UUID(), sessionId: foreignSegment ? UUID() : id,
                                      activity: .init(id: UUID(), name: "Preparación"),
                                      startedAt: date(20), endedAt: segmentEnd.map(date))],
                     pauses: [.init(startedAt: date(50), endedAt: date(60))],
                     version: 1, teachingContextId: UUID(), teachingContext: nil)
    }

    @Test func rangeChangeAllowsExpansionAndTrimmingOnlyUnclassifiedEdges() throws {
        let session = historicalSession()
        try SessionEditValidator.validateRangeChange(session: session, startedAt: date(-10), endedAt: date(120))
        try SessionEditValidator.validateRangeChange(session: session, startedAt: date(20), endedAt: date(60))
        #expect(session.startedAt == date(0))
        #expect(session.endedAt == date(100))
        #expect(session.segments[0].endedAt == date(40))
        #expect(session.pauses[0].endedAt == date(60))
    }

    @Test func rangeChangeRejectsClippingActivitiesOrPauses() {
        let session = historicalSession()
        #expect(throws: DraftValidationError.periodOutsideSession) {
            try SessionEditValidator.validateRangeChange(session: session, startedAt: date(21), endedAt: date(100))
        }
        #expect(throws: DraftValidationError.pauseOutsideSession) {
            try SessionEditValidator.validateRangeChange(session: session, startedAt: date(0), endedAt: date(59))
        }
    }

    @Test func rangeChangeRejectsCorruptSourceEvenIfNewBoundsWouldContainIt() {
        #expect(throws: DraftValidationError.pauseOutsideSession) {
            try SessionEditValidator.validateRangeChange(session: historicalSession(originalEnd: 45),
                                                        startedAt: date(0), endedAt: date(100))
        }
        for session in [historicalSession(segmentEnd: nil), historicalSession(foreignSegment: true)] {
            #expect(throws: DraftValidationError.invalidPeriodRange) {
                try SessionEditValidator.validateRangeChange(session: session, startedAt: date(0), endedAt: date(100))
            }
        }
    }

    @Test func rangeChangeRequiresClosedCompletedSessionAndValidNewBounds() {
        for session in [historicalSession(state: .started), historicalSession(state: .paused),
                        historicalSession(state: .cancelled), historicalSession(originalEnd: nil)] {
            #expect(throws: SessionEditDraftError.sessionNotCompleted) {
                try SessionEditValidator.validateRangeChange(session: session, startedAt: date(0), endedAt: date(100))
            }
        }
        for end in [Double.nan, .infinity, -.infinity, 0, -1] {
            #expect(throws: DraftValidationError.invalidSessionRange) {
                try SessionEditValidator.validateRangeChange(session: historicalSession(), startedAt: date(0), endedAt: date(end))
            }
        }
    }

    private func date(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }
    private func period(_ start: Double, _ end: Double, classified: Bool = true, id: UUID = UUID()) -> DraftActivityPeriod {
        .init(id: id, activity: classified ? .init(id: UUID(), name: "Preparación") : nil,
              startedAt: date(start), endedAt: date(end))
    }
    private func validate(_ periods: [DraftActivityPeriod], pauses: [SessionPause] = [], complete: Bool = false) throws {
        try SessionEditValidator.validate(startedAt: date(0), endedAt: date(100),
            periods: periods, pauses: pauses, requiresCompleteClassification: complete)
    }

    @Test func acceptsUnsortedContiguousDistributionExcludingPauses() throws {
        try validate([period(60, 100), period(0, 20), period(20, 40)],
                     pauses: [.init(startedAt: date(40), endedAt: date(60))], complete: true)
    }

    @Test func historicalGapsAndUnclassifiedPeriodsRemainAllowedUntilConfirmation() throws {
        let draft = [period(10, 30, classified: false), period(50, 100)]
        try validate(draft)
        #expect(throws: DraftValidationError.unclassifiedPeriod) { try validate(draft, complete: true) }
        try validate([])
        #expect(throws: DraftValidationError.unclassifiedTime) { try validate([], complete: true) }
    }

    @Test(arguments: [0.0001, 10.0])
    func rejectsEvenSmallUnclassifiedGaps(_ gap: Double) throws {
        #expect(throws: DraftValidationError.unclassifiedTime) {
            try validate([period(0, 50), period(50 + gap, 100)], complete: true)
        }
        #expect(throws: DraftValidationError.unclassifiedTime) { try validate([period(gap, 100)], complete: true) }
        #expect(throws: DraftValidationError.unclassifiedTime) { try validate([period(0, 100 - gap)], complete: true) }
    }

    @Test func rejectsPeriodOverlapOutsideRangeAndDuplicateIdentity() {
        #expect(throws: DraftValidationError.periodOverlap) { try validate([period(0, 60), period(50, 100)]) }
        #expect(throws: DraftValidationError.periodOutsideSession) { try validate([period(-1, 100)]) }
        #expect(throws: DraftValidationError.periodOutsideSession) { try validate([period(0, 101)]) }
        let id = UUID()
        #expect(throws: DraftValidationError.duplicatePeriodID) { try validate([period(0, 50, id: id), period(50, 100, id: id)]) }
    }

    @Test func rejectsInvalidPausesAndActivityCrossingPause() {
        #expect(throws: DraftValidationError.invalidPauseRange) {
            try validate([], pauses: [.init(startedAt: date(20), endedAt: nil)])
        }
        #expect(throws: DraftValidationError.pauseOutsideSession) {
            try validate([], pauses: [.init(startedAt: date(90), endedAt: date(101))])
        }
        #expect(throws: DraftValidationError.pauseOverlap) {
            try validate([], pauses: [.init(startedAt: date(10), endedAt: date(30)), .init(startedAt: date(20), endedAt: date(40))])
        }
        #expect(throws: DraftValidationError.periodOverlapsPause) {
            try validate([period(0, 100)], pauses: [.init(startedAt: date(40), endedAt: date(60))])
        }
    }

    @Test(arguments: [Double.nan, .infinity, -.infinity, 0, -1])
    func rejectsNonFiniteOrNonPositiveRanges(_ end: Double) {
        #expect(throws: DraftValidationError.invalidSessionRange) {
            try SessionEditValidator.validate(startedAt: date(0), endedAt: date(end), periods: [], pauses: [], requiresCompleteClassification: false)
        }
        #expect(throws: DraftValidationError.invalidPeriodRange) { try validate([period(0, end)]) }
        #expect(throws: DraftValidationError.invalidPauseRange) {
            try validate([], pauses: [.init(startedAt: date(0), endedAt: date(end))])
        }
    }
}

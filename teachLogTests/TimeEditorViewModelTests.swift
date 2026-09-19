import Foundation
import Testing
@testable import teachLog

private actor EditorStub: SessionTimeEditing {
    let draft: SessionEditDraft
    var failSave = false
    var failPrepare = false
    var prepared: SyncState?
    var discarded = false
    var prepareCalls = 0
    var failSync = false
    init(draft: SessionEditDraft) { self.draft = draft }
    func setFailures(save: Bool, prepare: Bool) { failSave = save; failPrepare = prepare }
    func setPrepared(_ state: SyncState, failSync: Bool) { prepared = state; self.failSync = failSync }
    func open(sessionID: UUID) -> SessionTimeEditorState {
        if let prepared { return .prepared(.init(batchID: UUID(), eventIDs: [UUID()]), prepared) }
        return .draft(draft)
    }
    func save(_ draft: SessionEditDraft) throws { if failSave { throw TrackingError.invalidStoredData } }
    func prepare(_ draft: SessionEditDraft) throws -> PreparedSessionEdit {
        prepareCalls += 1
        if failPrepare { throw SessionEditDraftError.staleDraft }
        return .init(batchID: UUID(), eventIDs: [UUID()])
    }
    func discard(sessionID: UUID) { discarded = true }
    func synchronize() throws { if failSync { throw URLError(.notConnectedToInternet) } }
}

@MainActor struct TimeEditorViewModelTests {
    @Test(arguments: [SyncState.pending, .error])
    func preparedChangesRemainProtectedAfterFailedSync(_ state: SyncState) async throws {
        let draft = try draft(), service = EditorStub(draft: draft)
        await service.setPrepared(state, failSync: true)
        let model = TimeEditorViewModel(sessionID: draft.original.id, service: service,
                                       makePicker: { _ in fatalError("Prepared changes must not open picker") })
        await model.load()
        model.distribute(periodID: draft.periods[0].id)
        await model.save()
        await model.discard()
        await model.retrySync()
        #expect(model.preparedState == state)
        #expect(model.draft == nil && model.distribution == nil)
        #expect(!model.canSave && !model.didSave && !model.didDiscard && !model.isBusy)
        #expect(model.errorMessage != nil)
        #expect(await service.prepareCalls == 0)
        #expect(await service.discarded == false)
    }

    private func draft(duration: TimeInterval = 100) throws -> SessionEditDraft {
        let id = UUID(), start = Date(timeIntervalSince1970: 1000), end = start.addingTimeInterval(duration)
        return try SessionEditDraft(session: .init(id: id, captureMode: .live, state: .completed,
            startedAt: start, endedAt: end,
            segments: [.init(id: UUID(), sessionId: id, activity: .init(id: UUID(), name: "Preparación"), startedAt: start, endedAt: end)],
            pauses: [], version: 1, teachingContextId: UUID(), teachingContext: nil))
    }
    @Test func failedDraftSavePreservesParentAndFailedPreparationDoesNotAnnounceSuccess() async throws {
        let draft = try draft(), service = EditorStub(draft: draft)
        let model = TimeEditorViewModel(sessionID: draft.original.id, service: service, makePicker: { _ in fatalError("Unused picker") })
        await model.load()
        #expect(!model.canSave)
        var distribution = try draft.distribution(periodID: draft.periods[0].id)
        distribution.assignLastActivity(.init(id: UUID(), name: "Evaluación"))
        await service.setFailures(save: true, prepare: false)
        #expect(await model.confirm(distribution) != nil)
        #expect(model.draft?.periods == draft.periods)
        await service.setFailures(save: false, prepare: true)
        #expect(await model.confirm(distribution) == nil)
        #expect(model.canSave)
        await model.save()
        #expect(!model.didSave)
        #expect(model.errorMessage != nil)
        await service.setFailures(save: false, prepare: false)
        await model.save()
        #expect(model.didSave)
    }
    @Test func distributionSelectionPreservesAddedActivityAcrossReferences() throws {
        let source = try draft().periods[0]
        let original = DraftActivityPeriod(id: source.id, activity: source.activity, startedAt: source.startedAt,
                                           endedAt: source.startedAt.addingTimeInterval(600))
        let selection = PeriodDistributionSelection(draft: try PeriodDistributionDraft(period: original))
        let sameSelection = selection
        try selection.draft.reduceLast(endingAt: original.startedAt.addingTimeInterval(300))
        try selection.draft.appendUnclassified()
        let activity = ActivityReference(id: UUID(), name: "Evaluación")
        selection.draft.assignLastActivity(activity)
        #expect(sameSelection.draft.periods.count == 2)
        #expect(sameSelection.draft.periods.last?.activity == activity)
    }
    @Test func deactivationClearsDraftAndPreventsActions() async throws {
        let draft = try draft(duration: 120), service = EditorStub(draft: draft)
        let model = TimeEditorViewModel(sessionID: draft.original.id, service: service, makePicker: { _ in fatalError("Unused picker") })
        await model.load()
        model.distribute(periodID: draft.periods[0].id)
        model.activityNames = [draft.periods[0].id: "Preparación"]
        #expect(model.distribution != nil)
        model.deactivate()
        await model.load()
        await model.save()
        #expect(model.draft == nil && model.distribution == nil && !model.didSave)
        #expect(model.activityNames.isEmpty)
    }

    @Test func distributionRequiresTwoCompleteMinutes() async throws {
        for (duration, allowed) in [(119.999, false), (120.0, true)] {
            let draft = try draft(duration: duration)
            let model = TimeEditorViewModel(sessionID: draft.original.id, service: EditorStub(draft: draft),
                                            makePicker: { _ in fatalError("Unused picker") })
            await model.load()
            let periodID = try #require(model.draft?.periods.first?.id)
            #expect(model.canDistribute(periodID: periodID) == allowed)
            model.distribute(periodID: periodID)
            #expect((model.distribution != nil) == allowed)
        }
    }
}

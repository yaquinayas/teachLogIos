import Foundation
import Testing
@testable import teachLog

private struct HomeTestCatalog: TeachingContextsRepository, ActivityCatalogRepository {
    func contexts() async throws -> TeachingContextsResult {
        .init(items: [], cachedAt: Date(), isCached: false)
    }
    func activities(contextID: UUID, search: String, limit: Int, offset: Int) async throws -> ActivityCatalogPage {
        .init(items: [], limit: limit, offset: offset)
    }
}

private actor HomeTestService: LiveSessionService {
    enum Failure: Sendable { case save, unauthorized, network }
    let failure: Failure
    private var completed = false
    private(set) var syncCalls = 0
    private let id = UUID()
    init(failure: Failure) { self.failure = failure }
    func snapshot() async throws -> LiveSessionSnapshot {
        let start = Date(timeIntervalSince1970: 1_789_000_000)
        let session = ActivitySession(id: id, captureMode: .live,
            state: completed ? .completed : .started, startedAt: start,
            endedAt: completed ? start.addingTimeInterval(60) : nil,
            segments: [], pauses: [], version: nil, teachingContextId: UUID(), teachingContext: nil)
        return .init(active: completed ? nil : session, recent: [session],
                     syncStates: [id: .pending], activityNames: [:],
                     remoteVerificationPending: false, remoteConflict: false)
    }
    func refreshRemote() async throws {}
    func start(contextID: UUID, activity: ActivityDefinition) async throws { throw TrackingError.invalidTransition }
    func pause() async throws { throw TrackingError.invalidTransition }
    func resume(activity: ActivityDefinition?) async throws { throw TrackingError.invalidTransition }
    func changeActivity(_ activity: ActivityDefinition) async throws { throw TrackingError.invalidTransition }
    func complete() async throws {
        switch failure {
        case .save: throw CocoaError(.fileWriteOutOfSpace)
        case .unauthorized: throw HTTPError.status(401)
        case .network: completed = true
        }
    }
    func synchronize() async throws {
        syncCalls += 1
        if failure == .network { throw URLError(.notConnectedToInternet) }
    }
}

private actor HomeTestEditorService: SessionTimeEditing {
    func open(sessionID: UUID) throws -> SessionTimeEditorState { throw TrackingError.sessionNotFound }
    func save(_ draft: SessionEditDraft) {}
    func prepare(_ draft: SessionEditDraft) throws -> PreparedSessionEdit { throw TrackingError.invalidTransition }
    func discard(sessionID: UUID) {}
    func synchronize() {}
}

@MainActor struct HomeViewModelTests {
    private func withModel(failure: HomeTestService.Failure,
                           makeEditor: ((UUID) -> TimeEditorViewModel)? = nil,
                           body: (HomeViewModel, HomeTestService) async throws -> Void) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("home-tests-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let container = try TeachLogPersistence.makeContainer(url: directory.appendingPathComponent("test.store"))
        let service = HomeTestService(failure: failure)
        let model = HomeViewModel(service: service, contexts: HomeTestCatalog(), catalog: HomeTestCatalog(),
                                  cache: SwiftDataCatalogCache(modelContainer: container), teacherID: UUID(),
                                  makeEditor: makeEditor)
        await model.refresh()
        try await body(model, service)
        model.deactivate()
    }

    @Test func failedSaveKeepsSessionAndDoesNotAnnounceCompletion() async throws {
        try await withModel(failure: .save) { model, service in
            let id = model.snapshot?.active?.id
            let calls = await service.syncCalls
            await model.complete()
            #expect(model.snapshot?.active?.id == id)
            #expect(model.notice == nil)
            #expect(model.errorMessage != nil)
            #expect(!model.isWorking)
            #expect(await service.syncCalls == calls)
        }
    }

    @Test func unauthorizedCompletionClearsHomeWithoutSuccess() async throws {
        try await withModel(failure: .unauthorized) { model, _ in
            var invalidations = 0
            model.onAuthenticationLost = { invalidations += 1 }
            await model.complete()
            #expect(invalidations == 1)
            #expect(model.snapshot == nil)
            #expect(model.notice == nil)
            #expect(model.contexts.isEmpty)
        }
    }

    @Test func networkFailureDoesNotUndoSavedCompletion() async throws {
        try await withModel(failure: .network) { model, _ in
            await model.complete()
            await model.synchronize()
            #expect(model.notice == "Sesión finalizada")
            #expect(model.snapshot?.active == nil)
            #expect(model.snapshot?.recent.first?.state == .completed)
            #expect(model.snapshot?.syncStates.values.first == .pending)
            #expect(model.errorMessage == nil)
        }
    }

    @Test func completedUnclassifiedSessionOpensEditorFromHome() async throws {
        var requestedID: UUID?
        try await withModel(failure: .network, makeEditor: { id in
            requestedID = id
            return TimeEditorViewModel(sessionID: id, service: HomeTestEditorService(), makePicker: { _ in
                fatalError("El selector no debe abrirse en esta prueba")
            })
        }) { model, _ in
            await model.complete()
            let sessionID = try #require(model.snapshot?.recent.first?.id)
            model.completePending(sessionID: sessionID)
            #expect(requestedID == sessionID)
            #expect(model.pendingEditor?.id == sessionID)
        }
    }

    @Test func retrospectiveSavePublishesConfirmation() async throws {
        try await withModel(failure: .network) { model, _ in
            model.retrospectiveDidSave()
            #expect(model.notice == "Actividad pasada guardada")
        }
    }
}

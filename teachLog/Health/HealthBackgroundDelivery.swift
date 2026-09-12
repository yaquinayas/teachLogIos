import Foundation

actor HealthBackgroundDelivery: HealthBackgroundActivating {
    private let authentication: DefaultAuthenticationRepository
    private let reader: any HealthKitReading
    private let repository: any HealthRepository
    private let sync: HealthSyncService
    private var started = false
    private var synchronizing = false

    init(authentication: DefaultAuthenticationRepository, reader: any HealthKitReading,
         repository: any HealthRepository, sync: HealthSyncService) {
        self.authentication = authentication
        self.reader = reader
        self.repository = repository
        self.sync = sync
    }

    func startIfConfigured() async {
        guard !started,
              let teacherID = try? await authentication.teacherID(),
              (try? await repository.isConfigured(teacherID: teacherID)) == true else { return }
        await start(teacherID: teacherID)
    }

    func activate() async {
        guard !started, let teacherID = try? await authentication.teacherID() else { return }
        await start(teacherID: teacherID)
    }

    func synchronizeIfConfigured() async throws {
        guard !synchronizing,
              let teacherID = try? await authentication.teacherID(),
              try await repository.isConfigured(teacherID: teacherID) else { return }
        synchronizing = true
        defer { synchronizing = false }
        if !started { await start(teacherID: teacherID) }
        for dataType in HealthDataType.allCases {
            try await drain(teacherID: teacherID, dataType: dataType)
        }
    }

    private func start(teacherID: UUID) async {
        do {
            try await reader.startBackgroundDelivery { [weak self] dataType in
                await self?.captureNotification(teacherID: teacherID, dataType: dataType)
            }
            started = true
        } catch {
            started = false
        }
    }

    private func captureNotification(teacherID: UUID, dataType: HealthDataType) async {
        guard (try? await authentication.teacherID()) == teacherID else { return }
        let pending = try? await repository.pendingOperations(teacherID: teacherID, dataType: dataType)
        if pending?.isEmpty == true {
            do {
                let anchor = try await repository.confirmedAnchor(teacherID: teacherID, dataType: dataType)
                let page = try await reader.readPage(dataType: dataType, anchorData: anchor)
                try await repository.stage(teacherID: teacherID, dataType: dataType,
                                           operations: page.operations, nextAnchor: page.nextAnchorData)
            } catch {
                return
            }
        }
        Task { [weak self] in
            try? await self?.synchronizeIfConfigured()
        }
    }

    private func drain(teacherID: UUID, dataType: HealthDataType) async throws {
        try await sync.synchronize(dataType: dataType, teacherID: teacherID)
        var hasMore = true
        while hasMore {
            let anchor = try await repository.confirmedAnchor(teacherID: teacherID, dataType: dataType)
            let page = try await reader.readPage(dataType: dataType, anchorData: anchor)
            try await repository.stage(teacherID: teacherID, dataType: dataType,
                                       operations: page.operations, nextAnchor: page.nextAnchorData)
            hasMore = page.hasMore
            try await sync.synchronize(dataType: dataType, teacherID: teacherID)
        }
    }
}

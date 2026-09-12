import Foundation

actor DefaultHealthProfileService: HealthProfileService {
    private let teacherID: UUID
    private let reader: any HealthKitReading
    private let repository: any HealthRepository
    private let sync: HealthSyncService
    private let background: (any HealthBackgroundActivating)?

    init(teacherID: UUID, reader: any HealthKitReading, repository: any HealthRepository,
         sync: HealthSyncService, background: (any HealthBackgroundActivating)? = nil) {
        self.teacherID = teacherID
        self.reader = reader
        self.repository = repository
        self.sync = sync
        self.background = background
    }

    func status() async throws -> HealthProfileSnapshot {
        try await repository.profileSnapshot(teacherID: teacherID, available: reader.isAvailable)
    }

    func connectAndSynchronize() async throws -> HealthProfileSnapshot {
        try await reader.requestReadAuthorization()
        let snapshot = try await synchronize()
        await background?.activate()
        return snapshot
    }

    func synchronize() async throws -> HealthProfileSnapshot {
        guard reader.isAvailable else { throw HealthKitClientError.unavailable }
        for dataType in [HealthDataType.heartRate, .steps] {
            try await sync.synchronize(dataType: dataType, teacherID: teacherID)
            var hasMore = true
            while hasMore {
                hasMore = try await readAndStage(dataType: dataType)
                try await sync.synchronize(dataType: dataType, teacherID: teacherID)
            }
        }
        return try await status()
    }

    private func readAndStage(dataType: HealthDataType) async throws -> Bool {
        let anchor = try await repository.confirmedAnchor(teacherID: teacherID, dataType: dataType)
        let page = try await reader.readPage(dataType: dataType, anchorData: anchor)
        try await repository.stage(teacherID: teacherID, dataType: dataType,
                                   operations: page.operations, nextAnchor: page.nextAnchorData)
        return page.hasMore
    }
}

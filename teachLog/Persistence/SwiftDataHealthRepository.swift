import Foundation
import SwiftData

@ModelActor
actor SwiftDataHealthRepository: HealthRepository {
    func stage(teacherID: UUID, dataType: HealthDataType, operations: [AppleHealthOperationDTO], nextAnchor: Data) throws {
        try transaction {
            guard let state = try stateRecord(teacherID: teacherID, dataType: dataType, create: true) else {
                throw HealthPersistenceError.invalidStoredData
            }
            guard state.pendingAnchorData == nil, state.pendingGenerationId == nil else {
                throw HealthPersistenceError.pendingAnchorExists
            }
            guard operations.allSatisfy({ $0.dataType == dataType }) else {
                throw HealthPersistenceError.invalidStoredData
            }
            if operations.isEmpty {
                state.confirmedAnchorData = nextAnchor
                state.initialSyncComplete = true
                state.lastSuccessfulSyncAt = Date()
                state.lastError = nil
                return
            }
            let generationID = UUID()
            let encoder = BackendJSON.encoder()
            encoder.outputFormatting = [.sortedKeys]
            for operation in operations {
                let sourceID = try sourceRecordID(operation)
                let operationKey = "\(teacherID.uuidString):\(dataType.rawValue):\(sourceID):\(operation.operation.rawValue)"
                let duplicate = try modelContext.fetchCount(FetchDescriptor<HealthOutboxRecord>(predicate: #Predicate {
                    $0.operationKey == operationKey
                }))
                guard duplicate == 0 else { throw HealthPersistenceError.duplicateOperation }
                modelContext.insert(HealthOutboxRecord(
                    teacherID: teacherID,
                    dataType: dataType,
                    operation: operation,
                    sourceRecordID: sourceID,
                    generationID: generationID,
                    payloadData: try encoder.encode(operation),
                    createdAt: Date()
                ))
            }
            state.pendingAnchorData = nextAnchor
            state.pendingGenerationId = generationID
            state.lastError = nil
        }
    }

    func pendingOperations(teacherID: UUID, dataType: HealthDataType) throws -> [PendingHealthOperation] {
        let records = try modelContext.fetch(FetchDescriptor<HealthOutboxRecord>(
            predicate: #Predicate {
                $0.teacherId == teacherID && $0.dataType == dataType.rawValue && $0.syncState == "PENDING"
            },
            sortBy: [SortDescriptor(\.createdAt), SortDescriptor(\.id)]
        ))
        return try records.map(domain)
    }

    func confirmedAnchor(teacherID: UUID, dataType: HealthDataType) throws -> Data? {
        try stateRecord(teacherID: teacherID, dataType: dataType, create: false)?.confirmedAnchorData
    }

    func beginAttempt(teacherID: UUID, ids: Set<UUID>, at: Date) throws {
        try transaction {
            let records = try records(teacherID: teacherID, ids: ids)
            guard !records.isEmpty, records.allSatisfy({ $0.syncState == HealthSyncState.pending.rawValue }) else {
                throw HealthPersistenceError.invalidAcknowledgement
            }
            for record in records {
                record.syncState = HealthSyncState.syncing.rawValue
                record.attemptCount += 1
                record.lastAttemptAt = at
            }
        }
    }

    func finishAttempt(teacherID: UUID, ids: Set<UUID>, functionalError: Bool) throws {
        try transaction {
            let records = try records(teacherID: teacherID, ids: ids)
            for record in records where record.syncState == HealthSyncState.syncing.rawValue {
                record.syncState = functionalError ? HealthSyncState.error.rawValue : HealthSyncState.pending.rawValue
                record.lastError = functionalError ? "Request requires review" : nil
            }
        }
    }

    func acknowledge(teacherID: UUID, ids: Set<UUID>) throws {
        try transaction {
            let records = try records(teacherID: teacherID, ids: ids)
            guard !records.isEmpty,
                  records.allSatisfy({ $0.syncState == HealthSyncState.syncing.rawValue }),
                  Set(records.map(\.generationId)).count == 1,
                  let generationID = records.first?.generationId,
                  let dataType = records.first.flatMap({ HealthDataType(rawValue: $0.dataType) }) else {
                throw HealthPersistenceError.invalidAcknowledgement
            }
            let generationCount = try modelContext.fetchCount(FetchDescriptor<HealthOutboxRecord>(predicate: #Predicate {
                $0.teacherId == teacherID && $0.generationId == generationID
            }))
            guard generationCount == records.count,
                  let state = try stateRecord(teacherID: teacherID, dataType: dataType, create: false),
                  state.pendingGenerationId == generationID,
                  let pendingAnchor = state.pendingAnchorData else {
                throw HealthPersistenceError.invalidAcknowledgement
            }
            for record in records { modelContext.delete(record) }
            state.confirmedAnchorData = pendingAnchor
            state.pendingAnchorData = nil
            state.pendingGenerationId = nil
            state.initialSyncComplete = true
            state.lastSuccessfulSyncAt = Date()
            state.lastError = nil
        }
    }

    func recoverInterruptedAttempts(teacherID: UUID) throws {
        try transaction {
            let records = try modelContext.fetch(FetchDescriptor<HealthOutboxRecord>(predicate: #Predicate {
                $0.teacherId == teacherID && $0.syncState == "SYNCING"
            }))
            for record in records { record.syncState = HealthSyncState.pending.rawValue }
        }
    }

    func profileSnapshot(teacherID: UUID, available: Bool) throws -> HealthProfileSnapshot {
        let states = try modelContext.fetch(FetchDescriptor<HealthSyncStateRecord>(predicate: #Predicate {
            $0.teacherId == teacherID
        }))
        let outbox = try modelContext.fetch(FetchDescriptor<HealthOutboxRecord>(predicate: #Predicate {
            $0.teacherId == teacherID
        }))
        let state: HealthConnectionState
        if outbox.contains(where: { $0.syncState == HealthSyncState.error.rawValue }) {
            state = .requiresReview
        } else if outbox.contains(where: { $0.syncState == HealthSyncState.syncing.rawValue }) {
            state = .syncing
        } else if states.isEmpty {
            state = .notConfigured
        } else {
            state = .ready
        }
        return HealthProfileSnapshot(
            available: available,
            state: state,
            lastSuccessfulSyncAt: states.compactMap(\.lastSuccessfulSyncAt).max()
        )
    }

    func isConfigured(teacherID: UUID) throws -> Bool {
        try modelContext.fetchCount(FetchDescriptor<HealthSyncStateRecord>(predicate: #Predicate {
            $0.teacherId == teacherID
        })) > 0
    }

    private func sourceRecordID(_ operation: AppleHealthOperationDTO) throws -> String {
        let value: String?
        switch operation.operation {
        case .upsert:
            guard operation.appleHealthSampleID == nil, operation.record != nil else {
                throw HealthPersistenceError.invalidStoredData
            }
            value = operation.record?.appleHealthSampleID
        case .delete:
            guard operation.record == nil else { throw HealthPersistenceError.invalidStoredData }
            value = operation.appleHealthSampleID
        }
        guard let value, UUID(uuidString: value) != nil else { throw HealthPersistenceError.invalidStoredData }
        return value
    }

    private func domain(_ record: HealthOutboxRecord) throws -> PendingHealthOperation {
        guard let dataType = HealthDataType(rawValue: record.dataType),
              let operation = try? BackendJSON.decoder().decode(AppleHealthOperationDTO.self, from: record.payloadData),
              operation.dataType == dataType,
              try sourceRecordID(operation) == record.sourceRecordId else {
            throw HealthPersistenceError.invalidStoredData
        }
        return PendingHealthOperation(id: record.id, dataType: dataType, operation: operation,
                                      generationID: record.generationId, attemptCount: record.attemptCount)
    }

    private func stateRecord(teacherID: UUID, dataType: HealthDataType, create: Bool) throws -> HealthSyncStateRecord? {
        let key = HealthSyncStateRecord.key(teacherID: teacherID, dataType: dataType)
        var descriptor = FetchDescriptor<HealthSyncStateRecord>(predicate: #Predicate { $0.key == key })
        descriptor.fetchLimit = 1
        if let existing = try modelContext.fetch(descriptor).first { return existing }
        guard create else { return nil }
        let record = HealthSyncStateRecord(teacherID: teacherID, dataType: dataType)
        modelContext.insert(record)
        return record
    }

    private func records(teacherID: UUID, ids: Set<UUID>) throws -> [HealthOutboxRecord] {
        let values = try modelContext.fetch(FetchDescriptor<HealthOutboxRecord>(predicate: #Predicate {
            $0.teacherId == teacherID
        })).filter { ids.contains($0.id) }
        guard Set(values.map(\.id)) == ids else { throw HealthPersistenceError.invalidAcknowledgement }
        return values
    }

    private func transaction<T>(_ work: () throws -> T) throws -> T {
        modelContext.autosaveEnabled = false
        do {
            let result = try work()
            try modelContext.save()
            return result
        } catch {
            modelContext.rollback()
            throw error
        }
    }
}

import Foundation

actor HealthSyncService {
    private let repository: any HealthRepository
    private let authentication: DefaultAuthenticationRepository
    private let baseURL: URL
    private var syncingTypes: Set<HealthDataType> = []

    init(repository: any HealthRepository, authentication: DefaultAuthenticationRepository, baseURL: URL) {
        self.repository = repository
        self.authentication = authentication
        self.baseURL = baseURL
    }

    func synchronize(dataType: HealthDataType, teacherID expected: UUID? = nil) async throws {
        guard !syncingTypes.contains(dataType) else { return }
        syncingTypes.insert(dataType)
        defer { syncingTypes.remove(dataType) }
        let teacherID = try await authentication.teacherID()
        if let expected, expected != teacherID { return }
        try await repository.recoverInterruptedAttempts(teacherID: teacherID)
        let pending = try await repository.pendingOperations(teacherID: teacherID, dataType: dataType)
        guard !pending.isEmpty else { return }
        guard pending.count <= HealthSyncConstants.maximumBatchOperations else {
            throw HealthSyncError.batchTooLarge
        }
        let ids = Set(pending.map(\.id))
        let body = AppleHealthBatchRequestDTO(operations: pending.map(\.operation))
        let encoder = BackendJSON.encoder()
        encoder.outputFormatting = [.sortedKeys]
        let encoded = try encoder.encode(body)
        guard encoded.count <= HealthSyncConstants.maximumBodyBytes else {
            throw HealthSyncError.bodyTooLarge
        }
        var request = URLRequest(url: baseURL.appendingPathComponent(TeachLogEndpoint.appleHealthBatch.path))
        request.httpMethod = TeachLogEndpoint.appleHealthBatch.method.rawValue
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = encoded
        try await repository.beginAttempt(teacherID: teacherID, ids: ids, at: Date())
        do {
            let response = try await authentication.sendAuthorized(request, teacherID: teacherID)
            let result = try BackendJSON.decoder().decode(AppleHealthBatchResponseDTO.self, from: response.data)
            try validate(result.results, pending: pending)
            try await repository.acknowledge(teacherID: teacherID, ids: ids)
        } catch {
            try await repository.finishAttempt(
                teacherID: teacherID,
                ids: ids,
                functionalError: isFunctional(error)
            )
            throw error
        }
    }

    private func validate(
        _ results: [AppleHealthOperationResultDTO],
        pending: [PendingHealthOperation]
    ) throws {
        guard results.count == pending.count else { throw HealthSyncError.invalidAcknowledgement }
        for (index, pair) in zip(results, pending).enumerated() {
            let result = pair.0
            let operation = pair.1.operation
            let sourceID = operation.record?.appleHealthSampleID ?? operation.appleHealthSampleID
            guard result.operationIndex == index,
                  result.dataType == operation.dataType,
                  result.appleHealthSampleID == sourceID else {
                throw HealthSyncError.invalidAcknowledgement
            }
            switch (operation.operation, result.status) {
            case (.upsert, .accepted), (.upsert, .ignored), (.delete, .deleted), (.delete, .ignored): break
            default: throw HealthSyncError.invalidAcknowledgement
            }
        }
    }

    private func isFunctional(_ error: Error) -> Bool {
        if error is DecodingError || error as? HealthSyncError == .invalidAcknowledgement { return true }
        if case HTTPError.status(let status) = error {
            return [400, 403, 409, 413, 415, 422].contains(status)
        }
        return false
    }
}

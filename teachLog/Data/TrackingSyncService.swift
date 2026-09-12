import Foundation

/// One coordinator per shared repository. Scheduling is added with the app lifecycle.
actor TrackingSyncService {
    private let repository: any TrackingRepository
    private let authentication: DefaultAuthenticationRepository
    private let baseURL: URL
    private var isSyncing = false

    init(repository: any TrackingRepository, authentication: DefaultAuthenticationRepository, baseURL: URL) {
        self.repository = repository
        self.authentication = authentication
        self.baseURL = baseURL
    }

    /// Sends bounded batches until the outbox is empty or a response makes no local progress.
    func synchronize(teacherID expected: UUID? = nil) async throws {
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        let teacherID = try await authentication.teacherID()
        if let expected, expected != teacherID { return }
        try await repository.recoverInterruptedAttempts(teacherID: teacherID)
        while true {
            try Task.checkCancellation()
            let events = try await repository.nextBatch(teacherID: teacherID)
            guard !events.isEmpty else { return }
            let ids = Set(events.map(\.id))
            var request = URLRequest(url: baseURL.appendingPathComponent("activity-events/batch"))
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let encoder = BackendJSON.encoder()
            encoder.outputFormatting = [.sortedKeys]
            request.httpBody = try encoder.encode(EventBatchRequestDTO(events: events.map { try TrackingEventMapper.payload($0) }))
            try await repository.beginAttempt(teacherID: teacherID, eventIDs: ids, at: Date())
            do {
                let response = try await authentication.sendAuthorized(request, teacherID: teacherID)
                guard response.statusCode == 200 else { throw HTTPError.invalidResponse }
                let batch = try BackendJSON.decoder().decode(EventBatchResponseDTO.self, from: response.data)
                func uuids(_ strings: [String]) throws -> Set<UUID> {
                    let values = try strings.map { raw -> UUID in
                        guard let id = UUID(uuidString: raw) else { throw TrackingError.invalidAcknowledgement }
                        return id
                    }
                    guard Set(values).count == values.count else { throw TrackingError.invalidAcknowledgement }
                    return Set(values)
                }
                try await repository.acknowledge(teacherID: teacherID, sentIDs: ids,
                    accepted: uuids(batch.accepted), ignored: uuids(batch.ignored), rejected: uuids(batch.rejected.map(\.eventId)))
                let nextIDs = Set(try await repository.nextBatch(teacherID: teacherID).map(\.id))
                if nextIDs == ids { return }
            } catch {
                var functional = false
                if case HTTPError.status(let status) = error {
                    functional = [400, 403, 404, 409, 415, 422].contains(status)
                }
                try await repository.finishAttempt(teacherID: teacherID, eventIDs: ids, functionalError: functional)
                throw error
            }
        }
    }
}

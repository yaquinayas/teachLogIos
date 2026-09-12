import Foundation
import SwiftData
import Testing
@testable import teachLog

private actor HealthCredentials: CredentialStore {
    func read() -> Credentials? {
        .init(accessToken: OnboardingTestFixtures.token, refreshToken: "test", tokenType: "Bearer",
              expiresIn: 3_600, issuedAt: Date())
    }
    func save(_ credentials: Credentials) {}
    func clear() {}
}

private actor HealthTransport: HTTPTransport {
    enum Mode { case accepted, timeout, mismatched, conflict }
    let mode: Mode
    private(set) var requests: [URLRequest] = []

    init(_ mode: Mode) { self.mode = mode }

    func send(_ request: URLRequest) throws -> HTTPResponse {
        requests.append(request)
        if mode == .timeout { throw URLError(.timedOut) }
        if mode == .conflict {
            return HTTPResponse(data: Data("{\"code\":\"VERSION_CONFLICT\",\"error\":\"conflict\"}".utf8), statusCode: 409)
        }
        let body = try BackendJSON.decoder().decode(AppleHealthBatchRequestDTO.self, from: request.httpBody ?? Data())
        let results = body.operations.enumerated().map { index, operation in
            AppleHealthOperationResultDTO(
                operationIndex: index,
                dataType: operation.dataType,
                appleHealthSampleID: mode == .mismatched ? UUID().uuidString : sourceID(operation),
                status: operation.operation == .delete ? .deleted : .accepted
            )
        }
        return HTTPResponse(data: try JSONEncoder().encode(AppleHealthBatchResponseDTO(results: results)), statusCode: 200)
    }

    private func sourceID(_ operation: AppleHealthOperationDTO) -> String {
        operation.record?.appleHealthSampleID ?? operation.appleHealthSampleID ?? ""
    }
}

struct HealthSyncTests {
    private let teacherID = OnboardingTestFixtures.teacherID

    private func repository() throws -> SwiftDataHealthRepository {
        let schema = Schema([HealthOutboxRecord.self, HealthSyncStateRecord.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return SwiftDataHealthRepository(modelContainer: try ModelContainer(for: schema, configurations: [configuration]))
    }

    private func operation() -> AppleHealthOperationDTO {
        .upsert(record: AppleHealthRecordDTO(
            appleHealthSampleID: UUID().uuidString,
            startAt: Date(timeIntervalSince1970: 1_789_206_400),
            endAt: Date(timeIntervalSince1970: 1_789_206_460),
            dataOrigin: "com.huami.midong",
            value: 842,
            unit: .steps
        ), dataType: .steps)
    }

    private func service(repository: SwiftDataHealthRepository, transport: HealthTransport) -> HealthSyncService {
        let baseURL = URL(string: "http://localhost:8084/")!
        let authentication = DefaultAuthenticationRepository(
            store: HealthCredentials(), transport: transport, authBaseURL: URL(string: "http://localhost:8080/")!
        )
        return HealthSyncService(repository: repository, authentication: authentication, baseURL: baseURL)
    }

    @Test func sendsDedicatedAuthenticatedRequestAndPromotesAnchor() async throws {
        let repository = try repository()
        let anchor = Data([1, 2, 3])
        try await repository.stage(teacherID: teacherID, dataType: .steps,
                                   operations: [operation()], nextAnchor: anchor)
        let transport = HealthTransport(.accepted)
        try await service(repository: repository, transport: transport).synchronize(dataType: .steps)
        let request = try #require(await transport.requests.first)
        #expect(request.url?.path == "/health-data/apple-health/batch")
        #expect(request.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer ") == true)
        #expect(try await repository.confirmedAnchor(teacherID: teacherID, dataType: .steps) == anchor)
        #expect(try await repository.pendingOperations(teacherID: teacherID, dataType: .steps).isEmpty)
    }

    @Test func timeoutPreservesExactOperationForRetry() async throws {
        let repository = try repository(), operation = operation()
        try await repository.stage(teacherID: teacherID, dataType: .steps,
                                   operations: [operation], nextAnchor: Data([1]))
        let transport = HealthTransport(.timeout)
        await #expect(throws: URLError.self) {
            try await service(repository: repository, transport: transport).synchronize(dataType: .steps)
        }
        let pending = try await repository.pendingOperations(teacherID: teacherID, dataType: .steps)
        #expect(pending.count == 1)
        #expect(pending.first?.operation.record?.appleHealthSampleID == operation.record?.appleHealthSampleID)
        #expect(pending.first?.attemptCount == 1)
        #expect(try await repository.confirmedAnchor(teacherID: teacherID, dataType: .steps) == nil)
    }

    @Test(arguments: [HealthTransport.Mode.mismatched, .conflict])
    fileprivate func functionalFailureRequiresReview(_ mode: HealthTransport.Mode) async throws {
        let repository = try repository()
        try await repository.stage(teacherID: teacherID, dataType: .steps,
                                   operations: [operation()], nextAnchor: Data([1]))
        await #expect(throws: Error.self) {
            try await service(repository: repository, transport: HealthTransport(mode)).synchronize(dataType: .steps)
        }
        #expect(try await repository.pendingOperations(teacherID: teacherID, dataType: .steps).isEmpty)
        #expect(try await repository.confirmedAnchor(teacherID: teacherID, dataType: .steps) == nil)
    }
}

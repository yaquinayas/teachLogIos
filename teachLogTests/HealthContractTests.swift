import Foundation
import Testing
@testable import teachLog

struct HealthContractTests {
    private let heartRateID = "8D0D9F1E-1111-2222-3333-444444444444"

    @Test func appleHealthEndpointUsesDedicatedPath() {
        #expect(TeachLogEndpoint.appleHealthBatch.method == .post)
        #expect(TeachLogEndpoint.appleHealthBatch.path == "health-data/apple-health/batch")
        #expect(HealthSyncConstants.initialHistoryDays == 15)
    }

    @Test func encodesHeartRateContractAndOmitsAbsentOptionals() throws {
        let record = AppleHealthRecordDTO(
            appleHealthSampleID: heartRateID,
            startAt: try #require(ISO8601DateFormatter().date(from: "2026-09-12T14:00:00Z")),
            endAt: try #require(ISO8601DateFormatter().date(from: "2026-09-12T14:00:00Z")),
            dataOrigin: "com.apple.health.test",
            value: Decimal(string: "78.25")!,
            unit: .heartRate,
            wasUserEntered: false,
            sourceRevision: AppleHealthSourceRevisionDTO(
                name: "Apple Watch",
                bundleIdentifier: "com.apple.health.test",
                operatingSystemVersion: "17.6.1"
            )
        )
        let body = AppleHealthBatchRequestDTO(operations: [.upsert(record: record, dataType: .heartRate)])
        let data = try BackendJSON.encoder().encode(body)
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let operations = try #require(json["operations"] as? [[String: Any]])
        let operation = try #require(operations.first)
        let encodedRecord = try #require(operation["record"] as? [String: Any])
        let revision = try #require(encodedRecord["source_revision"] as? [String: Any])

        #expect(operation["operation"] as? String == "UPSERT")
        #expect(operation["data_type"] as? String == "HEART_RATE")
        #expect(operation["apple_health_sample_id"] == nil)
        #expect(encodedRecord["apple_health_sample_id"] as? String == heartRateID)
        #expect(encodedRecord["unit"] as? String == "count/min")
        #expect(encodedRecord["value"] as? Double == 78.25)
        #expect(encodedRecord["additional_metadata"] as? [String: Any] != nil)
        #expect(encodedRecord["sync_identifier"] == nil)
        #expect(revision["operating_system_version"] as? String == "17.6.1")
        #expect(revision["version"] == nil)
    }

    @Test func encodesDeleteWithoutRecord() throws {
        let body = AppleHealthBatchRequestDTO(operations: [
            .delete(sampleID: heartRateID, dataType: .heartRate)
        ])
        let data = try BackendJSON.encoder().encode(body)
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let operations = try #require(json["operations"] as? [[String: Any]])
        let operation = try #require(operations.first)

        #expect(operation["operation"] as? String == "DELETE")
        #expect(operation["data_type"] as? String == "HEART_RATE")
        #expect(operation["apple_health_sample_id"] as? String == heartRateID)
        #expect(operation["record"] == nil)
    }

    @Test func decodesSuccessfulResponse() throws {
        let json = """
        {"results":[{"operation_index":0,"data_type":"STEPS","apple_health_sample_id":"45D8AB72-1111-2222-3333-444444444444","status":"ACCEPTED"}]}
        """
        let response = try BackendJSON.decoder().decode(AppleHealthBatchResponseDTO.self, from: Data(json.utf8))
        #expect(response.results.first?.dataType == .steps)
        #expect(response.results.first?.status == .accepted)
    }

    @Test func formatsOperatingSystemVersionCanonically() {
        let version = OperatingSystemVersion(majorVersion: 17, minorVersion: 6, patchVersion: 1)
        #expect(HealthKitRecordMapper.operatingSystemVersion(version) == "17.6.1")
    }
}

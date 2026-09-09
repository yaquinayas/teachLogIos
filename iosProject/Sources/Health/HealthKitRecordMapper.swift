import Foundation
import HealthKit

/// Adaptador provisional al contrato legado de Health Connect.
/// No enviar a producción hasta acordar con backend una identidad de fuente neutral.
public enum HealthKitRecordMapper {
    public static func heartRate(_ sample: HKQuantitySample) -> HealthOperationDTO {
        let bpm = sample.quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))
        return upsert(
            sample: sample,
            dataType: "HEART_RATE",
            extra: ["samples": .array([
                .object([
                    "occurred_at": .string(ISO8601DateFormatter.teachLog.string(from: sample.startDate)),
                    "beats_per_minute": .decimal(bpm),
                ])
            ])]
        )
    }

    public static func steps(_ sample: HKQuantitySample) -> HealthOperationDTO {
        upsert(
            sample: sample,
            dataType: "STEPS",
            extra: ["count": .decimal(sample.quantity.doubleValue(for: .count()))]
        )
    }

    public static func deletion(uuid: UUID, dataType: String) -> HealthOperationDTO {
        HealthOperationDTO(
            operation: "DELETE",
            dataType: dataType,
            record: nil,
            healthConnectRecordId: uuid.uuidString
        )
    }

    private static func upsert(
        sample: HKQuantitySample,
        dataType: String,
        extra: [String: JSONValue]
    ) -> HealthOperationDTO {
        let source = sample.sourceRevision.source
        let common: [String: JSONValue] = [
            "health_connect_record_id": .string(sample.uuid.uuidString),
            "last_modified_at": .string(ISO8601DateFormatter.teachLog.string(from: sample.endDate)),
            "client_record_id": .null,
            "client_record_version": .null,
            "start_at": .string(ISO8601DateFormatter.teachLog.string(from: sample.startDate)),
            "end_at": .string(ISO8601DateFormatter.teachLog.string(from: sample.endDate)),
            "start_zone_offset_seconds": .null,
            "end_zone_offset_seconds": .null,
            "data_origin": .string(source.bundleIdentifier),
            "recording_method": .string("UNKNOWN"),
            "device": .object([
                "manufacturer": sample.device?.manufacturer.map(JSONValue.string) ?? .null,
                "model": sample.device?.model.map(JSONValue.string) ?? .null,
                "type": .string("UNKNOWN"),
            ]),
            "additional_metadata": .object([:]),
        ]
        return HealthOperationDTO(
            operation: "UPSERT",
            dataType: dataType,
            record: common.merging(extra) { _, new in new },
            healthConnectRecordId: nil
        )
    }
}

private extension ISO8601DateFormatter {
    static let teachLog: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
}


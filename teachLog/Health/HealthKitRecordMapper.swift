import Foundation
import HealthKit

public enum HealthKitRecordMapper {
    public static func heartRate(_ sample: HKQuantitySample) -> AppleHealthOperationDTO {
        let unit = HKUnit.count().unitDivided(by: .minute())
        return upsert(
            sample: sample,
            dataType: .heartRate,
            value: Decimal(sample.quantity.doubleValue(for: unit)),
            unit: .heartRate
        )
    }

    public static func steps(_ sample: HKQuantitySample) -> AppleHealthOperationDTO {
        upsert(
            sample: sample,
            dataType: .steps,
            value: Decimal(sample.quantity.doubleValue(for: .count())),
            unit: .steps
        )
    }

    public static func deletion(uuid: UUID, dataType: HealthDataType) -> AppleHealthOperationDTO {
        .delete(sampleID: uuid.uuidString, dataType: dataType)
    }

    static func operatingSystemVersion(_ version: OperatingSystemVersion) -> String {
        "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }

    private static func upsert(
        sample: HKQuantitySample,
        dataType: HealthDataType,
        value: Decimal,
        unit: HealthUnit
    ) -> AppleHealthOperationDTO {
        let revision = sample.sourceRevision
        let metadata = sample.metadata ?? [:]
        let sourceRevision = AppleHealthSourceRevisionDTO(
            name: revision.source.name,
            bundleIdentifier: revision.source.bundleIdentifier,
            version: revision.version,
            productType: revision.productType,
            operatingSystemVersion: operatingSystemVersion(revision.operatingSystemVersion)
        )
        let device = sample.device.map {
            AppleHealthDeviceDTO(
                name: $0.name,
                manufacturer: $0.manufacturer,
                model: $0.model,
                hardwareVersion: $0.hardwareVersion,
                firmwareVersion: $0.firmwareVersion,
                softwareVersion: $0.softwareVersion,
                localIdentifier: $0.localIdentifier,
                udiDeviceIdentifier: $0.udiDeviceIdentifier
            )
        }
        let record = AppleHealthRecordDTO(
            appleHealthSampleID: sample.uuid.uuidString,
            startAt: sample.startDate,
            endAt: sample.endDate,
            dataOrigin: revision.source.bundleIdentifier,
            value: value,
            unit: unit,
            syncIdentifier: metadata[HKMetadataKeySyncIdentifier] as? String,
            syncVersion: (metadata[HKMetadataKeySyncVersion] as? NSNumber)?.int64Value,
            wasUserEntered: (metadata[HKMetadataKeyWasUserEntered] as? NSNumber)?.boolValue,
            sourceRevision: sourceRevision,
            device: device,
            timeZone: metadata[HKMetadataKeyTimeZone] as? String,
            additionalMetadata: [:]
        )
        return .upsert(record: record, dataType: dataType)
    }
}

import Foundation

public struct LoginRequestDTO: Codable, Sendable { public let email: String; public let password: String }
public struct RefreshTokenRequestDTO: Codable, Sendable {
    public let refreshToken: String
    enum CodingKeys: String, CodingKey { case refreshToken = "refresh_token" }
}
public struct LoginResponseDTO: Codable, Sendable {
    public let accessToken: String
    public let refreshToken: String
    public let tokenType: String
    public let expiresIn: Int64
    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token", refreshToken = "refresh_token"
        case tokenType = "token_type", expiresIn = "expires_in"
    }
}

public struct TaxonomyDTO: Codable, Sendable { public let id: String; public let code: String; public let name: String }
public struct ActivityDefinitionDTO: Codable, Sendable {
    public let id: String; public let code: String; public let name: String
    public let description: String?; public let active: Bool; public let updatedAt: String
    public let model: TaxonomyDTO?; public let category: TaxonomyDTO?
    enum CodingKeys: String, CodingKey { case id, code, name, description, active, model, category; case updatedAt = "updated_at" }
}
public struct ContextualDefinitionsPageDTO: Codable, Sendable { public let items: [ActivityDefinitionDTO]; public let limit: Int; public let offset: Int }

public struct AcademicPeriodDTO: Codable, Sendable {
    public let id: String; public let code: String; public let label: String
    public let startDate: String; public let endDate: String
    enum CodingKeys: String, CodingKey { case id, code, label; case startDate = "start_date"; case endDate = "end_date" }
}
public struct CourseDTO: Codable, Sendable { public let id: String; public let code: String; public let name: String }
public struct AcademicGroupDTO: Codable, Sendable { public let id: String; public let code: String; public let name: String }
public struct TeachingContextDTO: Codable, Sendable {
    public let id: String; public let period: AcademicPeriodDTO
    public let course: CourseDTO; public let group: AcademicGroupDTO
}
public struct TeachingContextsResponseDTO: Codable, Sendable { public let contexts: [TeachingContextDTO] }

public struct OnboardingDTO: Codable, Sendable {
    public let teacherId: String; public let status: String; public let completedAt: String?
    public let createdAt: String; public let updatedAt: String
    enum CodingKeys: String, CodingKey {
        case status; case teacherId = "teacher_id"; case completedAt = "completed_at"
        case createdAt = "created_at"; case updatedAt = "updated_at"
    }
}
public struct UpdateOnboardingRequestDTO: Codable, Sendable { public let status: String }

public struct ActivitySessionSummaryDTO: Codable, Sendable {
    public let id: String; public let teachingContextId: String; public let state: String
    public let captureMode: String; public let startedAt: String; public let endedAt: String?
    public let totalDurationSeconds: Int64; public let segmentCount: Int
    enum CodingKeys: String, CodingKey {
        case id, state; case teachingContextId = "teaching_context_id"; case captureMode = "capture_mode"
        case startedAt = "started_at"; case endedAt = "ended_at"
        case totalDurationSeconds = "total_duration_seconds"; case segmentCount = "segment_count"
    }
}
public struct ActivitySegmentDTO: Codable, Sendable {
    public let id: String; public let activityDefinitionId: String; public let activityName: String?
    public let startedAt: String; public let endedAt: String?
    enum CodingKeys: String, CodingKey {
        case id; case activityDefinitionId = "activity_definition_id"; case activityName = "activity_name"
        case startedAt = "started_at"; case endedAt = "ended_at"
    }
}
public struct StoredEventDTO: Codable, Sendable {
    public let id: String; public let deviceId: String; public let sequenceNumber: Int64
    public let eventType: String; public let occurredAt: String; public let payload: [String: JSONValue]
    enum CodingKeys: String, CodingKey {
        case id, payload; case deviceId = "device_id"; case sequenceNumber = "sequence_number"
        case eventType = "event_type"; case occurredAt = "occurred_at"
    }
}
public struct ActivitySessionDetailDTO: Codable, Sendable {
    public let id: String; public let teacherId: String; public let teachingContextId: String
    public let period: SessionPeriodDTO?; public let course: CourseDTO?; public let group: AcademicGroupDTO?
    public let state: String; public let captureMode: String; public let startedAt: String
    public let endedAt: String?; public let version: Int64
    public let segments: [ActivitySegmentDTO]; public let events: [StoredEventDTO]
    enum CodingKeys: String, CodingKey {
        case id, period, course, group, state, version, segments, events
        case teacherId = "teacher_id"; case teachingContextId = "teaching_context_id"
        case captureMode = "capture_mode"; case startedAt = "started_at"; case endedAt = "ended_at"
    }
}
public struct SessionPeriodDTO: Codable, Sendable {
    public let id: String; public let code: String; public let name: String?; public let label: String?
    public let startDate: String?; public let endDate: String?
    enum CodingKeys: String, CodingKey { case id, code, name, label; case startDate = "start_date"; case endDate = "end_date" }
}

public struct ActivitySuggestionRequestDTO: Codable, Sendable {
    public let teachingContextId: String; public let categoryId: String
    public let proposedName: String; public let proposedDescription: String?
    enum CodingKeys: String, CodingKey {
        case teachingContextId = "teaching_context_id"; case categoryId = "category_id"
        case proposedName = "proposed_name"; case proposedDescription = "proposed_description"
    }
}
public struct ActivitySuggestionUpdateRequestDTO: Codable, Sendable {
    public let proposedName: String; public let proposedDescription: String?
    enum CodingKeys: String, CodingKey { case proposedName = "proposed_name"; case proposedDescription = "proposed_description" }
}
public struct ActivitySuggestionDTO: Codable, Sendable {
    public let id: String; public let teacherId: String; public let teachingContextId: String
    public let category: TaxonomyDTO; public let model: TaxonomyDTO
    public let proposedName: String; public let proposedDescription: String?; public let status: String
    public let reviewComment: String?; public let reviewedAt: String?; public let reviewedBy: String?
    public let createdActivityDefinitionId: String?; public let createdAt: String; public let updatedAt: String
    enum CodingKeys: String, CodingKey {
        case id, category, model, status; case teacherId = "teacher_id"; case teachingContextId = "teaching_context_id"
        case proposedName = "proposed_name"; case proposedDescription = "proposed_description"
        case reviewComment = "review_comment"; case reviewedAt = "reviewed_at"; case reviewedBy = "reviewed_by"
        case createdActivityDefinitionId = "created_activity_definition_id"
        case createdAt = "created_at"; case updatedAt = "updated_at"
    }
}

public struct EventBatchRequestDTO: Codable, Sendable { public let events: [[String: JSONValue]] }
public struct RejectedEventDTO: Codable, Sendable {
    public let eventId: String; public let reason: String
    enum CodingKeys: String, CodingKey { case eventId = "event_id"; case reason }
}
public struct EventBatchResponseDTO: Codable, Sendable {
    public let accepted: [String]; public let ignored: [String]; public let rejected: [RejectedEventDTO]
}

public struct FormDTO: Codable, Sendable { public let id: String; public let formId: String; public let version: Int; public let structure: FormStructureDTO; enum CodingKeys: String, CodingKey { case id, version, structure; case formId = "form_id" } }
public struct FormStructureDTO: Codable, Sendable { public let components: [FormComponentDTO] }
public struct FormComponentDTO: Codable, Sendable { public let key: String; public let label: String; public let type: String; public let input: Bool?; public let data: FormComponentDataDTO? }
public struct FormComponentDataDTO: Codable, Sendable { public let values: [FormOptionDTO]? }
public struct FormOptionDTO: Codable, Sendable { public let label: String; public let value: String }
public struct SubmitResponseDTO: Codable, Sendable {
    public let formId: String; public let version: Int; public let data: [String: String]; public let metadata: FormMetadataDTO
    enum CodingKeys: String, CodingKey { case version, data, metadata; case formId = "form_id" }
}
public struct FormMetadataDTO: Codable, Sendable { public let sessionId: String; public let device: String; enum CodingKeys: String, CodingKey { case device; case sessionId = "session_id" } }

public struct HealthBatchRequestDTO: Codable, Sendable { public let operations: [HealthOperationDTO] }
public struct HealthOperationDTO: Codable, Sendable {
    public let operation: String; public let dataType: String
    public let record: [String: JSONValue]?; public let healthConnectRecordId: String?
    enum CodingKeys: String, CodingKey { case operation, record; case dataType = "data_type"; case healthConnectRecordId = "health_connect_record_id" }
}
public struct HealthBatchResponseDTO: Codable, Sendable { public let results: [HealthOperationResultDTO] }
public struct HealthOperationResultDTO: Codable, Sendable {
    public let operationIndex: Int; public let dataType: String
    public let healthConnectRecordId: String; public let status: String
    enum CodingKeys: String, CodingKey {
        case status; case operationIndex = "operation_index"; case dataType = "data_type"
        case healthConnectRecordId = "health_connect_record_id"
    }
}

public struct AppleHealthBatchRequestDTO: Codable, Sendable {
    public let operations: [AppleHealthOperationDTO]

    public init(operations: [AppleHealthOperationDTO]) { self.operations = operations }
}

public struct AppleHealthOperationDTO: Codable, Sendable {
    public let operation: HealthOperationKind
    public let dataType: HealthDataType
    public let appleHealthSampleID: String?
    public let record: AppleHealthRecordDTO?

    public static func upsert(record: AppleHealthRecordDTO, dataType: HealthDataType) -> Self {
        Self(operation: .upsert, dataType: dataType, appleHealthSampleID: nil, record: record)
    }

    public static func delete(sampleID: String, dataType: HealthDataType) -> Self {
        Self(operation: .delete, dataType: dataType, appleHealthSampleID: sampleID, record: nil)
    }

    enum CodingKeys: String, CodingKey {
        case operation, record
        case dataType = "data_type"
        case appleHealthSampleID = "apple_health_sample_id"
    }
}

public struct AppleHealthRecordDTO: Codable, Sendable {
    public let appleHealthSampleID: String
    public let startAt: Date
    public let endAt: Date
    public let dataOrigin: String
    public let value: Decimal
    public let unit: HealthUnit
    public let syncIdentifier: String?
    public let syncVersion: Int64?
    public let wasUserEntered: Bool?
    public let sourceRevision: AppleHealthSourceRevisionDTO?
    public let device: AppleHealthDeviceDTO?
    public let timeZone: String?
    public let additionalMetadata: [String: JSONValue]

    public init(appleHealthSampleID: String, startAt: Date, endAt: Date, dataOrigin: String,
                value: Decimal, unit: HealthUnit, syncIdentifier: String? = nil,
                syncVersion: Int64? = nil, wasUserEntered: Bool? = nil,
                sourceRevision: AppleHealthSourceRevisionDTO? = nil,
                device: AppleHealthDeviceDTO? = nil, timeZone: String? = nil,
                additionalMetadata: [String: JSONValue] = [:]) {
        self.appleHealthSampleID = appleHealthSampleID
        self.startAt = startAt
        self.endAt = endAt
        self.dataOrigin = dataOrigin
        self.value = value
        self.unit = unit
        self.syncIdentifier = syncIdentifier
        self.syncVersion = syncVersion
        self.wasUserEntered = wasUserEntered
        self.sourceRevision = sourceRevision
        self.device = device
        self.timeZone = timeZone
        self.additionalMetadata = additionalMetadata
    }

    enum CodingKeys: String, CodingKey {
        case value, unit, device
        case appleHealthSampleID = "apple_health_sample_id"
        case startAt = "start_at"
        case endAt = "end_at"
        case dataOrigin = "data_origin"
        case syncIdentifier = "sync_identifier"
        case syncVersion = "sync_version"
        case wasUserEntered = "was_user_entered"
        case sourceRevision = "source_revision"
        case timeZone = "time_zone"
        case additionalMetadata = "additional_metadata"
    }
}

public struct AppleHealthSourceRevisionDTO: Codable, Sendable {
    public let name: String?
    public let bundleIdentifier: String?
    public let version: String?
    public let productType: String?
    public let operatingSystemVersion: String?

    public init(name: String? = nil, bundleIdentifier: String? = nil, version: String? = nil,
                productType: String? = nil, operatingSystemVersion: String? = nil) {
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.version = version
        self.productType = productType
        self.operatingSystemVersion = operatingSystemVersion
    }

    enum CodingKeys: String, CodingKey {
        case name, version
        case bundleIdentifier = "bundle_identifier"
        case productType = "product_type"
        case operatingSystemVersion = "operating_system_version"
    }
}

public struct AppleHealthDeviceDTO: Codable, Sendable {
    public let name: String?
    public let manufacturer: String?
    public let model: String?
    public let hardwareVersion: String?
    public let firmwareVersion: String?
    public let softwareVersion: String?
    public let localIdentifier: String?
    public let udiDeviceIdentifier: String?

    public init(name: String? = nil, manufacturer: String? = nil, model: String? = nil,
                hardwareVersion: String? = nil, firmwareVersion: String? = nil,
                softwareVersion: String? = nil, localIdentifier: String? = nil,
                udiDeviceIdentifier: String? = nil) {
        self.name = name
        self.manufacturer = manufacturer
        self.model = model
        self.hardwareVersion = hardwareVersion
        self.firmwareVersion = firmwareVersion
        self.softwareVersion = softwareVersion
        self.localIdentifier = localIdentifier
        self.udiDeviceIdentifier = udiDeviceIdentifier
    }

    enum CodingKeys: String, CodingKey {
        case name, manufacturer, model
        case hardwareVersion = "hardware_version"
        case firmwareVersion = "firmware_version"
        case softwareVersion = "software_version"
        case localIdentifier = "local_identifier"
        case udiDeviceIdentifier = "udi_device_identifier"
    }
}

public struct AppleHealthBatchResponseDTO: Codable, Sendable {
    public let results: [AppleHealthOperationResultDTO]

    public init(results: [AppleHealthOperationResultDTO]) { self.results = results }
}

public struct AppleHealthOperationResultDTO: Codable, Sendable {
    public let operationIndex: Int
    public let dataType: HealthDataType
    public let appleHealthSampleID: String
    public let status: HealthOperationStatus

    public init(operationIndex: Int, dataType: HealthDataType, appleHealthSampleID: String,
                status: HealthOperationStatus) {
        self.operationIndex = operationIndex
        self.dataType = dataType
        self.appleHealthSampleID = appleHealthSampleID
        self.status = status
    }

    enum CodingKeys: String, CodingKey {
        case status
        case operationIndex = "operation_index"
        case dataType = "data_type"
        case appleHealthSampleID = "apple_health_sample_id"
    }
}

public enum JSONValue: Codable, Hashable, Sendable {
    case string(String), integer(Int64), decimal(Double), boolean(Bool)
    case object([String: JSONValue]), array([JSONValue]), null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(Bool.self) { self = .boolean(value) }
        else if let value = try? container.decode(Int64.self) { self = .integer(value) }
        else if let value = try? container.decode(Double.self) { self = .decimal(value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode([String: JSONValue].self) { self = .object(value) }
        else { self = .array(try container.decode([JSONValue].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .integer(let value): try container.encode(value)
        case .decimal(let value): try container.encode(value)
        case .boolean(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }
}

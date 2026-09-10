import Foundation

public enum TrackingEventMapper {
    public static func payload(_ event: PendingEvent) throws -> [String: JSONValue] {
        func date(_ value: Date) throws -> JSONValue {
            try JSONDecoder().decode(JSONValue.self, from: BackendJSON.encoder().encode(value))
        }
        var fields: [String: JSONValue] = [
            "event_id": .string(event.id.uuidString), "session_id": .string(event.sessionId.uuidString),
            "device_id": .string(event.deviceId), "sequence_number": .integer(event.sequenceNumber),
            "occurred_at": try date(event.occurredAt), "event_type": .string(event.payload.contractName)
        ]
        switch event.payload {
        case .sessionStarted(let mode, let context):
            fields["capture_mode"] = .string(mode.rawValue)
            fields["teaching_context_id"] = .string(context.uuidString)
        case .activityStarted(let id, let activity):
            fields["segment_id"] = .string(id.uuidString)
            fields["activity_definition_id"] = .string(activity.uuidString)
        case .sessionResumed(let id, let activity):
            fields["segment_id"] = .string(id.uuidString)
            if let activity { fields["activity_definition_id"] = .string(activity.uuidString) }
        case .activityEdited(let id, let activity, let start, let end):
            fields["segment_id"] = .string(id.uuidString)
            fields["activity_definition_id"] = .string(activity.uuidString)
            fields["started_at"] = try date(start)
            fields["ended_at"] = try date(end)
        case .activityDeleted(let id): fields["segment_id"] = .string(id.uuidString)
        case .sessionEdited(let start, let end):
            fields["started_at"] = try date(start)
            fields["ended_at"] = try date(end)
        case .sessionCancelled(let reason): if let reason { fields["reason"] = .string(reason) }
        case .sessionPaused, .sessionCompleted: break
        }
        return fields
    }
}

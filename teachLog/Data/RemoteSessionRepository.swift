import Foundation

actor DefaultRemoteSessionRepository: RemoteSessions, SessionHistoryRemote {
    let authentication: DefaultAuthenticationRepository
    let baseURL: URL
    let teacherID: UUID
    init(authentication: DefaultAuthenticationRepository, baseURL: URL, teacherID: UUID) {
        self.authentication = authentication; self.baseURL = baseURL; self.teacherID = teacherID
    }
    func active() async throws -> RemoteSessionSnapshot? {
        struct Identity: Decodable { let id: UUID }
        let data = try await get("activity-sessions/active")
        guard let identity = try BackendJSON.decoder().decode(Identity?.self, from: data) else { return nil }
        return try await detail(id: identity.id)
    }
    func page(limit: Int, offset: Int, filter: SessionHistoryFilter) async throws -> [RemoteSessionSnapshot] {
        guard (1...100).contains(limit), offset >= 0 else { throw SessionHistoryError.invalidPagination }
        guard [filter.startedFrom, filter.startedTo].compactMap({ $0 }).allSatisfy({ $0.timeIntervalSince1970.isFinite }) else {
            throw SessionHistoryError.invalidDateRange
        }
        if let from = filter.startedFrom, let to = filter.startedTo, from > to { throw SessionHistoryError.invalidDateRange }
        struct Identity: Decodable { let id: UUID }
        var components = URLComponents(url: baseURL.appendingPathComponent("activity-sessions"), resolvingAgainstBaseURL: false)!
        var query: [URLQueryItem] = [.init(name: "limit", value: String(limit)), .init(name: "offset", value: String(offset))]
        if let state = filter.state {
            let value: String
            switch state { case .started: value = "Started"; case .paused: value = "Paused"; case .completed: value = "Completed"; case .cancelled: value = "Cancelled" }
            query.append(.init(name: "state", value: value))
        }
        for (name, id) in [("academic_period_id", filter.academicPeriodID), ("course_id", filter.courseID),
                           ("group_id", filter.groupID), ("teaching_context_id", filter.teachingContextID)] {
            if let id { query.append(.init(name: name, value: id.uuidString.lowercased())) }
        }
        for (name, date) in [("started_from", filter.startedFrom), ("started_to", filter.startedTo)] {
            if let date {
                let value = try JSONDecoder().decode(String.self, from: BackendJSON.encoder().encode(date))
                query.append(.init(name: name, value: value))
            }
        }
        components.queryItems = query
        guard let url = components.url else { throw HTTPError.invalidResponse }
        var request = URLRequest(url: url); request.timeoutInterval = 10
        let response = try await authentication.sendAuthorized(request, teacherID: teacherID)
        let identities = try BackendJSON.decoder().decode([Identity].self, from: response.data)
        guard identities.count <= limit, Set(identities.map(\.id)).count == identities.count else { throw HTTPError.invalidResponse }
        var sessions: [RemoteSessionSnapshot] = []
        for identity in identities {
            try Task.checkCancellation()
            sessions.append(try await detail(id: identity.id))
        }
        return sessions
    }
    func detail(id: UUID) async throws -> RemoteSessionSnapshot {
        let data = try await get("activity-sessions/\(id.uuidString.lowercased())")
        let dto = try BackendJSON.decoder().decode(ActivitySessionDetailDTO.self, from: data)
        guard UUID(uuidString: dto.id) == id, UUID(uuidString: dto.teacherId) == teacherID else { throw AuthenticationError.sessionChanged }
        return try Self.snapshot(dto)
    }
    static func snapshot(_ dto: ActivitySessionDetailDTO) throws -> RemoteSessionSnapshot {
        guard let teacher = UUID(uuidString: dto.teacherId) else { throw TrackingError.invalidStoredData }
        let ids = try dto.events.map { event in
            guard let id = UUID(uuidString: event.id) else { throw TrackingError.invalidStoredData }
            return id
        }
        guard Set(ids).count == ids.count else { throw TrackingError.invalidStoredData }
        return RemoteSessionSnapshot(session: try map(dto), teacherID: teacher, recordedEventIDs: Set(ids))
    }
    private func get(_ path: String) async throws -> Data {
        var request = URLRequest(url: baseURL.appendingPathComponent(path)); request.timeoutInterval = 10
        return try await authentication.sendAuthorized(request, teacherID: teacherID).data
    }
    static func map(_ dto: ActivitySessionDetailDTO) throws -> ActivitySession {
        func uuid(_ raw: String) throws -> UUID {
            guard let id = UUID(uuidString: raw) else { throw TrackingError.invalidStoredData }; return id
        }
        func date(_ raw: String) throws -> Date {
            try BackendJSON.decoder().decode(Date.self, from: JSONEncoder().encode(raw))
        }
        let states: [String: SessionState] = ["Started": .started, "Paused": .paused, "Completed": .completed, "Cancelled": .cancelled]
        guard let state = states[dto.state], let mode = CaptureMode(rawValue: dto.captureMode) else { throw TrackingError.invalidStoredData }
        let id = try uuid(dto.id), contextID = try uuid(dto.teachingContextId)
        let start = try date(dto.startedAt), end = try dto.endedAt.map(date)
        let datedEvents: [(StoredEventDTO, Date)] = try dto.events.map { event in
            (event, try date(event.occurredAt))
        }
        let events = datedEvents.sorted { lhs, rhs in
            if lhs.1 == rhs.1 { return lhs.0.sequenceNumber < rhs.0.sequenceNumber }
            return lhs.1 < rhs.1
        }
        guard events.first?.0.eventType == "SessionStarted" else { throw TrackingError.invalidStoredData }
        var pauses: [SessionPause] = [], openPause: Date?
        for (event, at) in events {
            switch event.eventType {
            case "SessionPaused":
                guard openPause == nil else { throw TrackingError.invalidStoredData }; openPause = at
            case "SessionResumed":
                guard let opened = openPause, at > opened else { throw TrackingError.invalidStoredData }
                pauses.append(.init(startedAt: opened, endedAt: at)); openPause = nil
            case "SessionCompleted", "SessionCancelled":
                if let opened = openPause { pauses.append(.init(startedAt: opened, endedAt: at)); openPause = nil }
            case "SessionStarted", "ActivityStarted", "ActivityEdited", "ActivityDeleted", "SessionEdited": break
            default: throw TrackingError.invalidStoredData
            }
        }
        if let opened = openPause { pauses.append(.init(startedAt: opened, endedAt: nil)) }
        let segments = try dto.segments.map { segment in
            ActivitySegment(id: try uuid(segment.id), sessionId: id,
                activity: .init(id: try uuid(segment.activityDefinitionId), name: segment.activityName),
                startedAt: try date(segment.startedAt), endedAt: try segment.endedAt.map(date))
        }
        // Snapshot names remain useful even when a context is no longer selectable.
        var context: TeachingContext?
        if let period = dto.period, let course = dto.course, let group = dto.group,
           let first = period.startDate, let last = period.endDate {
            context = try DefaultTeachingContextsRepository.map(.init(id: contextID.uuidString,
                period: .init(id: period.id, code: period.code, label: period.label ?? period.name ?? period.code, startDate: first, endDate: last),
                course: course, group: group))
        }
        return ActivitySession(id: id, captureMode: mode, state: state, startedAt: start, endedAt: end,
            segments: segments, pauses: pauses, version: dto.version, teachingContextId: contextID, teachingContext: context)
    }
}

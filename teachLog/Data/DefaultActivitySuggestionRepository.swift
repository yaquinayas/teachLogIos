import Foundation

public actor DefaultActivitySuggestionRepository: ActivitySuggestionRepository {
    private let authentication: DefaultAuthenticationRepository
    private let baseURL: URL
    private let teacherID: UUID

    public init(authentication: DefaultAuthenticationRepository, baseURL: URL, teacherID: UUID) {
        self.authentication = authentication
        self.baseURL = baseURL
        self.teacherID = teacherID
    }

    public func suggestions() async throws -> [ActivitySuggestion] {
        let response = try await send(path: "activity-suggestions")
        return try BackendJSON.decoder().decode([ActivitySuggestionDTO].self, from: response.data).map(map)
    }

    public func suggestion(id: UUID) async throws -> ActivitySuggestion {
        let response = try await send(path: "activity-suggestions/\(id.uuidString.lowercased())")
        return try map(BackendJSON.decoder().decode(ActivitySuggestionDTO.self, from: response.data))
    }

    public func create(_ suggestion: NewActivitySuggestion) async throws -> ActivitySuggestion {
        let name = try validatedName(suggestion.proposedName)
        let body = ActivitySuggestionRequestDTO(
            teachingContextId: suggestion.teachingContextID.uuidString.lowercased(),
            categoryId: suggestion.categoryID.uuidString.lowercased(),
            proposedName: name,
            proposedDescription: normalized(suggestion.proposedDescription)
        )
        let response = try await send(path: "activity-suggestions", method: "POST", body: body)
        return try map(BackendJSON.decoder().decode(ActivitySuggestionDTO.self, from: response.data))
    }

    public func update(id: UUID, name: String, description: String?) async throws -> ActivitySuggestion {
        let current = try await suggestion(id: id)
        guard current.status == .pending else { throw ActivitySuggestionError.notPending }
        let body = ActivitySuggestionUpdateRequestDTO(
            proposedName: try validatedName(name), proposedDescription: normalized(description)
        )
        let response = try await send(path: "activity-suggestions/\(id.uuidString.lowercased())", method: "PATCH", body: body)
        return try map(BackendJSON.decoder().decode(ActivitySuggestionDTO.self, from: response.data))
    }

    public func delete(id: UUID) async throws {
        _ = try await send(path: "activity-suggestions/\(id.uuidString.lowercased())", method: "DELETE")
    }

    private func send(path: String, method: String = "GET") async throws -> HTTPResponse {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = method
        return try await authentication.sendAuthorized(request, teacherID: teacherID)
    }

    private func send<Body: Encodable & Sendable>(path: String, method: String, body: Body) async throws -> HTTPResponse {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try BackendJSON.encoder().encode(body)
        return try await authentication.sendAuthorized(request, teacherID: teacherID)
    }

    private func validatedName(_ value: String) throws -> String {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { throw ActivitySuggestionError.invalidName }
        return value
    }

    private func normalized(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func map(_ dto: ActivitySuggestionDTO) throws -> ActivitySuggestion {
        guard let id = UUID(uuidString: dto.id), let owner = UUID(uuidString: dto.teacherId),
              owner == teacherID, let context = UUID(uuidString: dto.teachingContextId),
              let category = taxonomy(dto.category), let model = taxonomy(dto.model),
              let status = ActivitySuggestionStatus(rawValue: dto.status),
              let createdAt = try? BackendJSON.decoder().decode(Date.self, from: Data("\"\(dto.createdAt)\"".utf8)),
              let updatedAt = try? BackendJSON.decoder().decode(Date.self, from: Data("\"\(dto.updatedAt)\"".utf8)) else {
            throw ActivitySuggestionError.invalidResponse
        }
        let activityID: UUID?
        if let raw = dto.createdActivityDefinitionId {
            guard let parsed = UUID(uuidString: raw) else { throw ActivitySuggestionError.invalidResponse }
            activityID = parsed
        } else { activityID = nil }
        return ActivitySuggestion(id: id, teacherID: owner, teachingContextID: context,
            category: category, model: model, proposedName: dto.proposedName,
            proposedDescription: dto.proposedDescription, status: status,
            reviewComment: dto.reviewComment, createdActivityDefinitionID: activityID,
            createdAt: createdAt, updatedAt: updatedAt)
    }

    private func taxonomy(_ dto: TaxonomyDTO) -> ActivityTaxonomyReference? {
        guard let id = UUID(uuidString: dto.id), !dto.code.isEmpty, !dto.name.isEmpty else { return nil }
        return .init(id: id, code: dto.code, name: dto.name)
    }
}

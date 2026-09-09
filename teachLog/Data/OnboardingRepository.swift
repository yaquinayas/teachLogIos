import Foundation

public actor DefaultOnboardingRepository: OnboardingRepository {
    private let authentication: DefaultAuthenticationRepository
    private let configuration: APIConfiguration
    private let submissions: any OnboardingSubmissionStore
    private var submitting = false

    public init(authentication: DefaultAuthenticationRepository, configuration: APIConfiguration,
                submissions: any OnboardingSubmissionStore) {
        self.authentication = authentication
        self.configuration = configuration
        self.submissions = submissions
    }

    public func isCompleted() async throws -> Bool {
        let teacherID = try await authentication.teacherID()
        let response: HTTPResponse
        do {
            response = try await authentication.sendAuthorized(URLRequest(url: configuration.trackingBaseURL.appendingPathComponent("users/me/onboarding")), teacherID: teacherID)
        } catch {
            if permitsCachedData(error), try await submissions.wasCompleted(teacherID: teacherID) { return true }
            throw error
        }
        let dto = try BackendJSON.decoder().decode(OnboardingDTO.self, from: response.data)
        guard UUID(uuidString: dto.teacherId) == teacherID else { throw AuthenticationError.sessionChanged }
        switch dto.status {
        case "Completed":
            try await submissions.setCompleted(true, teacherID: teacherID)
            try await submissions.remove(teacherID: teacherID, formID: configuration.onboardingFormID)
            return true
        case "Pending":
            try await submissions.setCompleted(false, teacherID: teacherID)
            if let receipt = try await submissions.read(teacherID: teacherID, formID: configuration.onboardingFormID) {
                guard receipt.state == .confirmed else { throw OnboardingError.submissionUnconfirmed }
                try await complete(teacherID: teacherID)
                return true
            }
            return false
        default: throw OnboardingError.unsupportedStatus
        }
    }

    public func loadForm() async throws -> OnboardingForm {
        let teacherID = try await authentication.teacherID()
        let path = "forms/\(configuration.onboardingFormID.uuidString.lowercased())/last_version"
        let response = try await authentication.sendAuthorized(URLRequest(url: configuration.formsBaseURL.appendingPathComponent(path)), teacherID: teacherID)
        let dto = try BackendJSON.decoder().decode(FormDTO.self, from: response.data)
        guard UUID(uuidString: dto.formId) == configuration.onboardingFormID,
              UUID(uuidString: dto.id) != nil else { throw OnboardingError.unsupportedForm }
        var fields: [OnboardingField] = []
        for field in dto.structure.components where field.input != false {
            let kind: OnboardingField.Kind
            switch field.type {
            case "textfield": kind = .text
            case "select":
                guard let values = field.data?.values else { throw OnboardingError.unsupportedForm }
                guard Set(values.map(\.value)).count == values.count else { throw OnboardingError.unsupportedForm }
                kind = .selection(values.map { .init(id: $0.value, label: $0.label) })
            default: throw OnboardingError.unsupportedForm
            }
            fields.append(.init(id: field.key, label: field.label, kind: kind))
        }
        guard !fields.isEmpty, Set(fields.map(\.id)).count == fields.count else {
            throw OnboardingError.unsupportedForm
        }
        return OnboardingForm(id: dto.id, formID: dto.formId, version: dto.version, fields: fields)
    }

    public func submit(_ answers: [String: String], form: OnboardingForm, submissionID: UUID) async throws {
        guard !submitting else { throw OnboardingError.submissionUnconfirmed }
        submitting = true
        defer { submitting = false }
        let teacherID = try await authentication.teacherID()
        guard let formID = UUID(uuidString: form.formID), formID == configuration.onboardingFormID,
              let versionID = UUID(uuidString: form.id) else { throw OnboardingError.unsupportedForm }
        if let existing = try await submissions.read(teacherID: teacherID, formID: formID) {
            guard existing.state == .confirmed else { throw OnboardingError.submissionUnconfirmed }
            return
        }
        let path = "forms/\(form.formID)/versions/\(form.id)/saveresponse"
        let body = SubmitResponseDTO(formId: form.formID, version: form.version, data: answers,
                                     metadata: FormMetadataDTO(sessionId: submissionID.uuidString, device: "iOS"))
        try await submissions.save(.init(teacherID: teacherID, formID: formID, versionID: versionID,
                                         submissionID: submissionID, state: .sending))
        do {
            _ = try await send(body, url: configuration.formsBaseURL.appendingPathComponent(path), method: "POST", teacherID: teacherID)
        } catch {
            // These responses definitively reject the request; transport failures and
            // server errors may have committed it and must not trigger an automatic POST.
            if case HTTPError.status(let code) = error, [400, 401, 403, 404, 409, 415, 422].contains(code) {
                try await submissions.remove(teacherID: teacherID, formID: formID)
                throw error
            }
            throw OnboardingError.submissionUnconfirmed
        }
        try await submissions.save(.init(teacherID: teacherID, formID: formID, versionID: versionID,
                                         submissionID: submissionID, state: .confirmed))
    }

    public func markCompleted() async throws {
        let teacherID = try await authentication.teacherID()
        guard let receipt = try await submissions.read(teacherID: teacherID, formID: configuration.onboardingFormID),
              receipt.state == .confirmed else { throw OnboardingError.submissionUnconfirmed }
        try await complete(teacherID: teacherID)
    }

    private func complete(teacherID: UUID) async throws {
        _ = try await send(UpdateOnboardingRequestDTO(status: "Completed"),
                           url: configuration.trackingBaseURL.appendingPathComponent("users/me/onboarding"), method: "PATCH", teacherID: teacherID)
        try await submissions.setCompleted(true, teacherID: teacherID)
        try await submissions.remove(teacherID: teacherID, formID: configuration.onboardingFormID)
    }

    private func send<Body: Encodable & Sendable>(_ body: Body, url: URL, method: String, teacherID: UUID) async throws -> HTTPResponse {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try BackendJSON.encoder().encode(body)
        return try await authentication.sendAuthorized(request, teacherID: teacherID)
    }
}

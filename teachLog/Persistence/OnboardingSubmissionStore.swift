import Foundation
import SwiftData

@Model final class OnboardingStateRecord {
    @Attribute(.unique) var teacherID: UUID
    var confirmedAt: Date
    init(teacherID: UUID) { self.teacherID = teacherID; confirmedAt = Date() }
}

@Model
final class OnboardingSubmissionRecord {
    @Attribute(.unique) var key: String
    var teacherID: UUID
    var formID: UUID
    var versionID: UUID
    var submissionID: UUID
    var state: String

    init(_ submission: OnboardingSubmission) {
        key = Self.key(teacherID: submission.teacherID, formID: submission.formID)
        teacherID = submission.teacherID
        formID = submission.formID
        versionID = submission.versionID
        submissionID = submission.submissionID
        state = submission.state.rawValue
    }

    static func key(teacherID: UUID, formID: UUID) -> String {
        teacherID.uuidString + ":" + formID.uuidString
    }
}

@ModelActor
actor SwiftDataOnboardingSubmissionStore: OnboardingSubmissionStore {
    func wasCompleted(teacherID: UUID) throws -> Bool {
        try modelContext.fetchCount(FetchDescriptor<OnboardingStateRecord>(predicate: #Predicate { $0.teacherID == teacherID })) > 0
    }
    func setCompleted(_ completed: Bool, teacherID: UUID) throws {
        modelContext.autosaveEnabled = false
        do {
            let records = try modelContext.fetch(FetchDescriptor<OnboardingStateRecord>(predicate: #Predicate { $0.teacherID == teacherID }))
            if completed {
                if let record = records.first { record.confirmedAt = Date() }
                else { modelContext.insert(OnboardingStateRecord(teacherID: teacherID)) }
            } else { for record in records { modelContext.delete(record) } }
            try modelContext.save()
        } catch { modelContext.rollback(); throw error }
    }
    func read(teacherID: UUID, formID: UUID) throws -> OnboardingSubmission? {
        guard let record = try find(teacherID: teacherID, formID: formID),
              let state = OnboardingSubmission.State(rawValue: record.state) else {
            if try find(teacherID: teacherID, formID: formID) != nil { throw OnboardingError.submissionUnconfirmed }
            return nil
        }
        return OnboardingSubmission(teacherID: record.teacherID, formID: record.formID,
                                    versionID: record.versionID, submissionID: record.submissionID, state: state)
    }

    func save(_ submission: OnboardingSubmission) throws {
        do {
            if let record = try find(teacherID: submission.teacherID, formID: submission.formID) {
                record.versionID = submission.versionID
                record.submissionID = submission.submissionID
                record.state = submission.state.rawValue
            } else {
                modelContext.insert(OnboardingSubmissionRecord(submission))
            }
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }
    }

    func remove(teacherID: UUID, formID: UUID) throws {
        do {
            if let record = try find(teacherID: teacherID, formID: formID) { modelContext.delete(record) }
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }
    }

    private func find(teacherID: UUID, formID: UUID) throws -> OnboardingSubmissionRecord? {
        let key = OnboardingSubmissionRecord.key(teacherID: teacherID, formID: formID)
        var descriptor = FetchDescriptor<OnboardingSubmissionRecord>(predicate: #Predicate { $0.key == key })
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }
}

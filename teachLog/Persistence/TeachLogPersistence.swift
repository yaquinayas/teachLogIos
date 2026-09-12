import Foundation
import SwiftData

enum TeachLogPersistence {
    static func makeContainer(url: URL? = nil) throws -> ModelContainer {
        let schema = Schema([OnboardingSubmissionRecord.self, OnboardingStateRecord.self, SessionRecord.self,
                             ActivitySegmentRecord.self, SessionPauseRecord.self,
                             PendingEventRecord.self, DeviceStateRecord.self,
                             HealthOutboxRecord.self, HealthSyncStateRecord.self,
                             RetrospectiveDraftRecord.self, RetrospectivePeriodRecord.self, SessionEditDraftRecord.self, DraftActivityPeriodRecord.self,
                             TeachingContextRecord.self, ActivityDefinitionRecord.self, ActivityCatalogPageRecord.self])
        let configuration: ModelConfiguration
        if let url {
            configuration = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        } else {
            configuration = ModelConfiguration(schema: schema, cloudKitDatabase: .none)
        }
        return try ModelContainer(for: schema, configurations: [configuration])
    }
}

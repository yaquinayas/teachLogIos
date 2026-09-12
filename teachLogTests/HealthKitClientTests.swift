import HealthKit
import Testing
@testable import teachLog

struct HealthKitClientTests {
    @Test func usesOnlyApprovedReadTypes() throws {
        let identifiers = try Set(HealthKitClient.quantityTypes().map(\.identifier))
        #expect(identifiers == [HKQuantityTypeIdentifier.heartRate.rawValue,
                                HKQuantityTypeIdentifier.stepCount.rawValue])
        #expect(HealthKitClient.pageLimit == 1_000)
    }

    @Test func rejectsInvalidArchivedAnchor() {
        #expect(throws: Error.self) {
            try HealthKitClient.decodeAnchor(Data("not-an-anchor".utf8))
        }
    }
}

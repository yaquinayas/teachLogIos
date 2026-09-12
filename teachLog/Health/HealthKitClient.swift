import Foundation
import HealthKit

struct HealthKitReadPage: Sendable {
    let operations: [AppleHealthOperationDTO]
    let nextAnchorData: Data
    let hasMore: Bool
}

enum HealthKitClientError: Error, Equatable {
    case unavailable
    case unsupportedType
    case invalidAnchor
    case invalidResult
}

private final class HealthObserverCompletion: @unchecked Sendable {
    private let action: () -> Void

    init(_ action: @escaping () -> Void) {
        self.action = action
    }

    func call() {
        action()
    }
}

protocol HealthKitReading: Sendable {
    var isAvailable: Bool { get }
    func requestReadAuthorization() async throws
    func readPage(dataType: HealthDataType, anchorData: Data?) async throws -> HealthKitReadPage
    func startBackgroundDelivery(
        changeHandler: @escaping @Sendable (HealthDataType) async -> Void
    ) async throws
}

final class HealthKitClient: HealthKitReading, @unchecked Sendable {
    static let pageLimit = 1_000

    private let store: HKHealthStore
    private let now: @Sendable () -> Date
    private let queryLock = NSLock()
    private var observerQueries: [HKObserverQuery] = []

    init(store: HKHealthStore = HKHealthStore(), now: @escaping @Sendable () -> Date = Date.init) {
        self.store = store
        self.now = now
    }

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    func requestReadAuthorization() async throws {
        guard isAvailable else { throw HealthKitClientError.unavailable }
        try await store.requestAuthorization(toShare: [], read: Set(try Self.quantityTypes()))
    }

    func readPage(dataType: HealthDataType, anchorData: Data?) async throws -> HealthKitReadPage {
        guard isAvailable else { throw HealthKitClientError.unavailable }
        let sampleType = try Self.quantityType(dataType)
        let anchor = try anchorData.map(Self.decodeAnchor)
        let predicate: NSPredicate? = anchor == nil
            ? HKQuery.predicateForSamples(
                withStart: Calendar(identifier: .gregorian).date(
                    byAdding: .day,
                    value: -HealthSyncConstants.initialHistoryDays,
                    to: now()
                ),
                end: nil,
                options: .strictStartDate
            )
            : nil

        return try await withCheckedThrowingContinuation { continuation in
            let query = HKAnchoredObjectQuery(
                type: sampleType,
                predicate: predicate,
                anchor: anchor,
                limit: Self.pageLimit
            ) { _, samples, deletedObjects, nextAnchor, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let samples, let deletedObjects, let nextAnchor else {
                    continuation.resume(throwing: HealthKitClientError.invalidResult)
                    return
                }
                do {
                    let mappedSamples = try samples.map { sample -> AppleHealthOperationDTO in
                        guard let quantity = sample as? HKQuantitySample else {
                            throw HealthKitClientError.invalidResult
                        }
                        switch dataType {
                        case .heartRate: return HealthKitRecordMapper.heartRate(quantity)
                        case .steps: return HealthKitRecordMapper.steps(quantity)
                        }
                    }
                    let deletions = deletedObjects.map {
                        HealthKitRecordMapper.deletion(uuid: $0.uuid, dataType: dataType)
                    }
                    continuation.resume(returning: HealthKitReadPage(
                        operations: mappedSamples + deletions,
                        nextAnchorData: try Self.encodeAnchor(nextAnchor),
                        hasMore: samples.count + deletedObjects.count == Self.pageLimit
                    ))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
            store.execute(query)
        }
    }

    func startBackgroundDelivery(
        changeHandler: @escaping @Sendable (HealthDataType) async -> Void
    ) async throws {
        guard isAvailable else { throw HealthKitClientError.unavailable }
        let types = try HealthDataType.allCases.map { ($0, try Self.quantityType($0)) }
        for (dataType, sampleType) in types {
            try await enableBackgroundDelivery(for: sampleType)
            let query = HKObserverQuery(sampleType: sampleType, predicate: nil) { _, completion, error in
                guard error == nil else {
                    completion()
                    return
                }
                let completion = HealthObserverCompletion(completion)
                Task {
                    await changeHandler(dataType)
                    completion.call()
                }
            }
            queryLock.withLock { observerQueries.append(query) }
            store.execute(query)
        }
    }

    private func enableBackgroundDelivery(for type: HKObjectType) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            store.enableBackgroundDelivery(for: type, frequency: .immediate) { success, error in
                if let error { continuation.resume(throwing: error) }
                else if success { continuation.resume() }
                else { continuation.resume(throwing: HealthKitClientError.invalidResult) }
            }
        }
    }

    func readAndStagePage(
        teacherID: UUID,
        dataType: HealthDataType,
        repository: any HealthRepository
    ) async throws -> Bool {
        let anchor = try await repository.confirmedAnchor(teacherID: teacherID, dataType: dataType)
        let page = try await readPage(dataType: dataType, anchorData: anchor)
        try await repository.stage(
            teacherID: teacherID,
            dataType: dataType,
            operations: page.operations,
            nextAnchor: page.nextAnchorData
        )
        return page.hasMore
    }

    static func quantityTypes() throws -> [HKQuantityType] {
        [try quantityType(.heartRate), try quantityType(.steps)]
    }

    static func quantityType(_ dataType: HealthDataType) throws -> HKQuantityType {
        let identifier: HKQuantityTypeIdentifier = switch dataType {
        case .heartRate: .heartRate
        case .steps: .stepCount
        }
        guard let type = HKObjectType.quantityType(forIdentifier: identifier) else {
            throw HealthKitClientError.unsupportedType
        }
        return type
    }

    static func encodeAnchor(_ anchor: HKQueryAnchor) throws -> Data {
        try NSKeyedArchiver.archivedData(withRootObject: anchor, requiringSecureCoding: true)
    }

    static func decodeAnchor(_ data: Data) throws -> HKQueryAnchor {
        guard let anchor = try NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: data) else {
            throw HealthKitClientError.invalidAnchor
        }
        return anchor
    }
}

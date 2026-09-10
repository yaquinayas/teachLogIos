import BackgroundTasks
import Foundation

actor BackgroundSyncPolicy {
    private var recoverableFailures = 0

    func nextDelay(after result: BackgroundSyncResult) -> TimeInterval? {
        switch result {
        case .success:
            recoverableFailures = 0
            return 15 * 60
        case .recoverableFailure, .expired:
            recoverableFailures += 1
            return min(6 * 60 * 60, 30 * 60 * pow(2, Double(recoverableFailures - 1)))
        case .functionalFailure:
            recoverableFailures = 0
            return nil
        }
    }
}

enum BackgroundSyncResult: Sendable, Equatable {
    case success
    case recoverableFailure
    case functionalFailure
    case expired
}

@MainActor final class BackgroundSyncController {
    static let identifier = "co.edu.unicauca.teachlog.tracking-refresh"

    private let synchronize: @Sendable () async throws -> Void
    private let policy = BackgroundSyncPolicy()

    init(synchronize: @escaping @Sendable () async throws -> Void) {
        self.synchronize = synchronize
    }

    func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.identifier, using: nil) { [weak self] task in
            guard let refresh = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            Task { @MainActor [weak self] in self?.handle(refresh) }
        }
    }

    func schedule(after delay: TimeInterval = 15 * 60) {
        let request = BGAppRefreshTaskRequest(identifier: Self.identifier)
        request.earliestBeginDate = Date().addingTimeInterval(delay)
        try? BGTaskScheduler.shared.submit(request)
    }

    private func handle(_ task: BGAppRefreshTask) {
        let work = Task { [synchronize, policy] in
            let result: BackgroundSyncResult
            do {
                try Task.checkCancellation()
                try await synchronize()
                result = Task.isCancelled ? .expired : .success
            } catch is CancellationError {
                result = .expired
            } catch {
                result = Self.isFunctional(error) ? .functionalFailure : .recoverableFailure
            }
            let delay = await policy.nextDelay(after: result)
            await MainActor.run {
                task.setTaskCompleted(success: result == .success)
                if let delay { self.schedule(after: delay) }
            }
        }
        task.expirationHandler = { work.cancel() }
    }

    nonisolated private static func isFunctional(_ error: Error) -> Bool {
        if error is AuthenticationError { return true }
        if case HTTPError.status(let status) = error {
            return [400, 403, 404, 409, 415, 422].contains(status)
        }
        return false
    }
}

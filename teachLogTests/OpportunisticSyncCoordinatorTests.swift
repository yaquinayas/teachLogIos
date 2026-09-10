import Testing
@testable import teachLog

private actor SyncInvocationRecorder {
    private(set) var count = 0
    func record() { count += 1 }
}

struct OpportunisticSyncCoordinatorTests {
    @Test func foregroundAlwaysTriggersSynchronization() async {
        let recorder = SyncInvocationRecorder()
        let coordinator = OpportunisticSyncCoordinator { await recorder.record() }

        await coordinator.enteredForeground()
        await coordinator.enteredForeground()

        #expect(await recorder.count == 2)
    }

    @Test func onlyConnectivityRecoveryTriggersSynchronization() async {
        let recorder = SyncInvocationRecorder()
        let coordinator = OpportunisticSyncCoordinator { await recorder.record() }

        await coordinator.connectionChanged(isAvailable: true)
        await coordinator.connectionChanged(isAvailable: true)
        await coordinator.connectionChanged(isAvailable: false)
        await coordinator.connectionChanged(isAvailable: false)
        await coordinator.connectionChanged(isAvailable: true)

        #expect(await recorder.count == 1)
    }
}

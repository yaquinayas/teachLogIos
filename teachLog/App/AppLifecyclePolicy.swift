import SwiftUI

enum AppLifecyclePolicy {
    static func shouldSynchronize(from previous: ScenePhase, to current: ScenePhase) -> Bool {
        previous == .background && current == .active
    }
}

import BackgroundTasks
import BlendCore
import os

/// Runs `maintain()` in the background when iOS allows it (R3).
enum BackgroundRefresh {
    /// Also listed in `project.yml`.
    static let identifier = "com.rgk582.blend.refresh"

    /// Call once from the app's `init`. iOS requires registration before launch finishes.
    static func start(_ people: any PeopleStoring) {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            schedule()
            let finished = OSAllocatedUnfairLock(initialState: false)
            let finish: @Sendable (Bool) -> Void = { success in
                let isFirst = finished.withLock { done in
                    defer { done = true }
                    return !done
                }
                if isFirst { task.setTaskCompleted(success: success) }
            }
            task.expirationHandler = { finish(false) }
            Task {
                await people.maintain()
                finish(true)
            }
        }
        schedule()
    }

    private static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 86_400)
        // Fails in the simulator and when the user turned Background App Refresh off. Launch runs the same work.
        try? BGTaskScheduler.shared.submit(request)
    }
}

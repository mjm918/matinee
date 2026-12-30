import Foundation

/// Threads of its own for work that stands still while it waits for a song or a film to be read. Swift has only as many shared
/// threads as the Mac has cores, and the readers in macOS 26 need one of them too: when all of them wait, nothing goes on, ever.
public final class SlowLane: TaskExecutor {
    public static let shared = SlowLane()
    private let queue = DispatchQueue(label: "app.matinee.slow", qos: .userInitiated, attributes: .concurrent)

    public func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        queue.async { job.runSynchronously(on: self.asUnownedTaskExecutor()) }
    }
}

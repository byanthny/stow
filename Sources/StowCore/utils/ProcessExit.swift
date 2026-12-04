import Dispatch
import Foundation

/// Waiting for another process to quit.
public enum ProcessExit {
    /// Waits until process `pid` exits, at most `timeout` seconds. Returns whether it is gone.
    public static func wait(for pid: pid_t, timeout: TimeInterval) async -> Bool {
        guard pid > 0, pid != getpid() else { return false }
        return await withCheckedContinuation { continuation in
            let queue = DispatchQueue(label: "ProcessExit")
            let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: queue)
            let once = Once(continuation: continuation, source: source)
            source.setEventHandler { once.finish(true) }
            source.resume()
            // A process that exited before the source started sends no event.
            queue.async { if !isRunning(pid) { once.finish(true) } }
            queue.asyncAfter(deadline: .now() + timeout) { once.finish(!isRunning(pid)) }
        }
    }

    private static func isRunning(_ pid: pid_t) -> Bool { kill(pid, 0) == 0 || errno == EPERM }

    /// Resumes the wait once; used only on the wait's queue.
    private final class Once: @unchecked Sendable {
        private var continuation: CheckedContinuation<Bool, Never>?
        private let source: DispatchSourceProcess

        init(continuation: CheckedContinuation<Bool, Never>, source: DispatchSourceProcess) {
            self.continuation = continuation
            self.source = source
        }

        func finish(_ exited: Bool) {
            guard let continuation else { return }
            self.continuation = nil
            source.cancel()
            continuation.resume(returning: exited)
        }
    }
}

import Darwin
import Foundation

/// Owns one child until its termination callback has run.
/// The lock protects launch/cancellation/exit state and all continuation ownership.
final class ManagedChildProcess: @unchecked Sendable {
    let process: Process
    private let lock = NSLock()
    private let gracePeriod: Duration
    private var launched = false
    private var cancelled = false
    private var exitStatus: Int32?
    private var waiters: [CheckedContinuation<Int32, Never>] = []
    private var escalation: Task<Void, Never>?

    init(process: Process, gracePeriod: Duration = .seconds(3)) {
        self.process = process
        self.gracePeriod = gracePeriod
    }

    func start() throws {
        try lock.withLock {
            guard !cancelled else { throw CancellationError() }
            process.terminationHandler = { [weak self] process in
                self?.didExit(process.terminationStatus)
            }
            do {
                try process.run()
                launched = true
            } catch {
                process.terminationHandler = nil
                throw error
            }
        }
    }

    func cancel() {
        lock.withLock {
            cancelled = true
            guard launched, exitStatus == nil, escalation == nil, process.isRunning else { return }
            process.terminate()
            escalation = Task.detached { [weak self, gracePeriod] in
                do { try await Task.sleep(for: gracePeriod) } catch { return }
                self?.forceTermination()
            }
        }
    }

    private func forceTermination() {
        lock.withLock {
            guard launched, exitStatus == nil, process.isRunning else { return }
            // Only this still-owned child is eligible for escalation.
            kill(process.processIdentifier, SIGKILL)
        }
    }

    func waitForExit() async -> Int32 {
        await withCheckedContinuation { continuation in
            let status = lock.withLock { () -> Int32? in
                if let exitStatus { return exitStatus }
                waiters.append(continuation)
                return nil
            }
            if let status { continuation.resume(returning: status) }
        }
    }

    private func didExit(_ status: Int32) {
        let pending = lock.withLock { () -> [CheckedContinuation<Int32, Never>] in
            guard exitStatus == nil else { return [] }
            exitStatus = status
            escalation?.cancel()
            escalation = nil
            process.terminationHandler = nil
            defer { waiters.removeAll() }
            return waiters
        }
        for waiter in pending { waiter.resume(returning: status) }
    }
}

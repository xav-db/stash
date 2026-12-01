import Foundation

/// The captured result of a finished subprocess.
public struct CommandOutput: Sendable, Equatable {
    public let status: Int32
    public let stdout: Data
    public let stderr: Data

    public init(status: Int32, stdout: Data, stderr: Data) {
        self.status = status
        self.stdout = stdout
        self.stderr = stderr
    }
}

public enum CommandError: Error, Equatable {
    case timedOut
}

/// Runs an executable with arguments. Arguments are passed as an argv array, never via a
/// shell, so values are not interpreted. The boundary exists so ``OnePasswordClient`` can be
/// tested without a real `op` binary.
public protocol CommandRunning: Sendable {
    func run(_ executable: URL, arguments: [String]) async throws -> CommandOutput
}

/// Runs real subprocesses.
///
/// Contract:
/// - stdin is `/dev/null`, so a subprocess can never block waiting for terminal input.
/// - stdout and stderr are read asynchronously, so large outputs cannot deadlock the pipes.
/// - The call completes when the process exits. Output still in flight gets a short grace
///   period, so a lingering grandchild holding the pipes open cannot block the caller.
/// - A process still running after `timeout` gets SIGTERM, then SIGKILL after a 2 s grace
///   period, and ``CommandError/timedOut`` is thrown.
/// - Cancelling the calling task stops the process the same way and throws
///   `CancellationError`, so an abandoned 1Password request does not keep running.
public struct ProcessRunner: CommandRunning {
    public let timeout: Duration

    public init(timeout: Duration) {
        self.timeout = timeout
    }

    public func run(_ executable: URL, arguments: [String]) async throws -> CommandOutput {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        let stdout = PipeCollector()
        let stderr = PipeCollector()
        process.standardOutput = stdout.pipe
        process.standardError = stderr.pipe

        let timedOut = LockedFlag()
        let gate = LaunchGate()

        let output = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<CommandOutput, any Error>) in
                process.terminationHandler = { process in
                    let grace = DispatchTime.now() + 0.5
                    let out = stdout.finish(waitingUntil: grace)
                    let err = stderr.finish(waitingUntil: grace)
                    // Only a process we actually killed counts as timed out; one that exited on
                    // its own just as the deadline hit keeps its real result.
                    if timedOut.isSet, process.terminationReason == .uncaughtSignal {
                        continuation.resume(throwing: CommandError.timedOut)
                    } else {
                        continuation.resume(
                            returning: CommandOutput(status: process.terminationStatus, stdout: out, stderr: err))
                    }
                }
                do {
                    try gate.launch { try process.run() }
                } catch {
                    stdout.close()
                    stderr.close()
                    continuation.resume(throwing: error)
                    return
                }
                let (seconds, attoseconds) = timeout.components
                DispatchQueue.global().asyncAfter(deadline: .now() + Double(seconds) + Double(attoseconds) / 1e18) {
                    guard process.isRunning else { return }
                    timedOut.set()
                    Self.stop(process)
                }
            }
        } onCancel: {
            gate.cancel { Self.stop(process) }
        }
        try Task.checkCancellation()
        return output
    }

    /// SIGTERM now, SIGKILL if the process is still alive after a grace period.
    private static func stop(_ process: Process) {
        guard process.isRunning else { return }
        process.terminate()
        let pid = process.processIdentifier
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
            guard process.isRunning else { return }
            kill(pid, SIGKILL)
        }
    }
}

/// Serialises launching against cancellation, so a cancel that arrives before or during
/// `Process.run()` is never lost: either the process is not started, or it is stopped as
/// soon as it has been.
private final class LaunchGate: @unchecked Sendable {
    private enum State { case notLaunched, running, cancelled }

    private let lock = NSLock()
    private var state = State.notLaunched

    /// Runs `start` unless already cancelled, in which case it throws `CancellationError`.
    func launch(_ start: () throws -> Void) throws {
        try lock.withLock {
            guard state == .notLaunched else { throw CancellationError() }
            try start()
            state = .running
        }
    }

    /// Marks the gate cancelled and calls `stop` if the process had been launched.
    func cancel(stop: () -> Void) {
        lock.withLock {
            if state == .running { stop() }
            state = .cancelled
        }
    }
}

/// Accumulates one pipe's output from `readabilityHandler` callbacks.
private final class PipeCollector: @unchecked Sendable {
    let pipe = Pipe()
    private let lock = NSLock()
    private var data = Data()
    /// Counting semaphore starting at 0: signalled once at EOF. Waiting with a deadline and a
    /// late signal both leave its value >= 0, which is safe to deallocate.
    private let eof = DispatchSemaphore(value: 0)

    init() {
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard let self else { return }
            guard !chunk.isEmpty else {
                handle.readabilityHandler = nil
                self.eof.signal()
                return
            }
            self.lock.withLock { self.data.append(chunk) }
        }
    }

    /// Waits for EOF until `deadline`, stops reading, and returns everything received.
    func finish(waitingUntil deadline: DispatchTime) -> Data {
        _ = eof.wait(timeout: deadline)
        pipe.fileHandleForReading.readabilityHandler = nil
        return lock.withLock { data }
    }

    func close() {
        pipe.fileHandleForReading.readabilityHandler = nil
        try? pipe.fileHandleForReading.close()
        try? pipe.fileHandleForWriting.close()
    }
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    func set() { lock.withLock { value = true } }
    var isSet: Bool { lock.withLock { value } }
}

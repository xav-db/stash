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
/// - stdout and stderr are drained concurrently, so large outputs cannot deadlock the pipe.
/// - A process still running after `timeout` is terminated and ``CommandError/timedOut`` is thrown.
public struct ProcessRunner: CommandRunning {
    public let timeout: Duration

    public init(timeout: Duration) {
        self.timeout = timeout
    }

    public func run(_ executable: URL, arguments: [String]) async throws -> CommandOutput {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr

        let timeout = timeout
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: error)
                    return
                }

                let timedOut = LockedFlag()
                let killer = DispatchWorkItem {
                    guard process.isRunning else { return }
                    timedOut.set()
                    process.terminate()
                }
                let (seconds, attoseconds) = timeout.components
                let delay = Double(seconds) + Double(attoseconds) / 1e18
                DispatchQueue.global().asyncAfter(deadline: .now() + delay, execute: killer)

                let outBox = DataBox()
                let group = DispatchGroup()
                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    outBox.data = stdout.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }
                let errData = stderr.fileHandleForReading.readDataToEndOfFile()
                group.wait()
                process.waitUntilExit()
                killer.cancel()

                if timedOut.isSet {
                    continuation.resume(throwing: CommandError.timedOut)
                } else {
                    continuation.resume(
                        returning: CommandOutput(
                            status: process.terminationStatus, stdout: outBox.data, stderr: errData))
                }
            }
        }
    }
}

/// Written by exactly one reader thread and read only after `DispatchGroup.wait()`,
/// which provides the happens-before edge.
private final class DataBox: @unchecked Sendable {
    var data = Data()
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    func set() { lock.withLock { value = true } }
    var isSet: Bool { lock.withLock { value } }
}

import Foundation

public struct CommandOutput: Sendable, Equatable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String

    public init(exitCode: Int32, stdout: String, stderr: String) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }

    public var isSuccess: Bool {
        exitCode == 0
    }

    public var combinedOutput: String {
        [stdout, stderr]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }
}

public protocol CommandExecuting: Sendable {
    func run(
        executable: String,
        arguments: [String],
        environment: [String: String]?
    ) async -> CommandOutput

    func runAsAdministrator(
        shellCommand: String,
        prompt: String
    ) async throws -> CommandOutput
}

public struct ShellRunner: CommandExecuting, Sendable {
    public init() {}

    public func run(
        executable: String,
        arguments: [String] = [],
        environment: [String: String]? = nil
    ) async -> CommandOutput {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments

            if let environment {
                var merged = ProcessInfo.processInfo.environment
                for (key, value) in environment {
                    merged[key] = value
                }
                process.environment = merged
            }

            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe
            process.standardInput = FileHandle.nullDevice

            // Read stdout & stderr concurrently to prevent pipe buffer deadlocks.
            let group = DispatchGroup()
            let stdoutBox = DataBox()
            let stderrBox = DataBox()

            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                stdoutBox.set(stdoutPipe.fileHandleForReading.readDataToEndOfFile())
                group.leave()
            }

            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                stderrBox.set(stderrPipe.fileHandleForReading.readDataToEndOfFile())
                group.leave()
            }

            process.terminationHandler = { proc in
                group.wait()
                let outStr = String(data: stdoutBox.get(), encoding: .utf8) ?? ""
                let errStr = String(data: stderrBox.get(), encoding: .utf8) ?? ""
                continuation.resume(
                    returning: CommandOutput(
                        exitCode: proc.terminationStatus,
                        stdout: outStr,
                        stderr: errStr
                    )
                )
            }

            do {
                try process.run()
            } catch {
                // Ensure read tasks unblock if launch fails
                try? stdoutPipe.fileHandleForWriting.close()
                try? stderrPipe.fileHandleForWriting.close()
                group.wait()
                continuation.resume(
                    returning: CommandOutput(
                        exitCode: -1,
                        stdout: "",
                        stderr: error.localizedDescription
                    )
                )
            }
        }
    }

    public func runAsAdministrator(
        shellCommand: String,
        prompt: String
    ) async throws -> CommandOutput {
        let escapedCommand = Self.escapeForAppleScript(shellCommand)
        let escapedPrompt = Self.escapeForAppleScript(prompt)
        let script = """
        do shell script "\(escapedCommand)" with administrator privileges with prompt "\(escapedPrompt)"
        """

        let result = await run(
            executable: "/usr/bin/osascript",
            arguments: ["-e", script]
        )

        if result.exitCode != 0 {
            let lowerErr = result.stderr.lowercased()
            if lowerErr.contains("-128")
                || lowerErr.contains("user canceled")
                || lowerErr.contains("用户已取消")
            {
                throw BuddyError.userCancelledAuthorization
            }
        }
        return result
    }

    public static func shellQuote(_ value: String) -> String {
        if value.isEmpty { return "''" }
        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    public static func buildShellCommand(executable: String, arguments: [String]) -> String {
        ([executable] + arguments).map(shellQuote).joined(separator: " ")
    }

    public static func escapeForAppleScript(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
    }
}

private final class DataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func set(_ newData: Data) {
        lock.lock()
        data = newData
        lock.unlock()
    }

    func get() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return data
    }
}

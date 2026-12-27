import Foundation

public struct CLIResult: Sendable {
    public let exitCode: Int32
    public let stdout: Data
    public let stderr: Data

    public init(exitCode: Int32, stdout: Data, stderr: Data) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

public protocol CLIRunner: Sendable {
    func run(
        executableURL: URL,
        arguments: [String],
        environment: [String: String],
        timeout: TimeInterval
    ) async throws -> CLIResult
}

public enum CLIError: Error, LocalizedError, Sendable {
    case launchFailed(String)
    case timedOut(TimeInterval)

    public var errorDescription: String? {
        switch self {
        case .launchFailed(let msg): return "Failed to launch CLI: \(msg)"
        case .timedOut(let seconds): return "CLI command timed out (\(Int(seconds))s)"
        }
    }
}

public struct ProcessCLIRunner: CLIRunner {
    public init() {}

    public func run(
        executableURL: URL,
        arguments: [String],
        environment: [String: String],
        timeout: TimeInterval = 20
    ) async throws -> CLIResult {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = executableURL
            process.arguments = arguments
            process.environment = environment
            process.standardInput = FileHandle.nullDevice

            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            final class State: @unchecked Sendable {
                let lock = NSLock()
                var finished = false
                var timedOut = false
                var stdoutData = Data()
                var stderrData = Data()
            }
            let state = State()

            do {
                try process.run()
            } catch {
                continuation.resume(throwing: CLIError.launchFailed(error.localizedDescription))
                return
            }

            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) {
                let shouldTerminate = state.lock.withLock { () -> Bool in
                    guard !state.finished else { return false }
                    state.timedOut = true
                    return true
                }
                if shouldTerminate && process.isRunning {
                    process.terminate()
                }
            }

            let group = DispatchGroup()
            group.enter()
            DispatchQueue.global(qos: .utility).async {
                let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                state.lock.withLock { state.stdoutData = data }
                group.leave()
            }
            group.enter()
            DispatchQueue.global(qos: .utility).async {
                let data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                state.lock.withLock { state.stderrData = data }
                group.leave()
            }

            DispatchQueue.global(qos: .utility).async {
                process.waitUntilExit()
                group.wait()

                let result: (Bool, Int32, Data, Data) = state.lock.withLock {
                    state.finished = true
                    return (state.timedOut, process.terminationStatus, state.stdoutData, state.stderrData)
                }

                if result.0 {
                    continuation.resume(throwing: CLIError.timedOut(timeout))
                } else {
                    continuation.resume(returning: CLIResult(
                        exitCode: result.1,
                        stdout: result.2,
                        stderr: result.3
                    ))
                }
            }
        }
    }
}

public enum AgyCLIResolver {
    public static func findBinary(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL? {
        let fm = FileManager.default

        var candidates: [URL] = []
        if let explicit = environment["ANTIGRAVITY_CLI_PATH"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !explicit.isEmpty {
            candidates.append(URL(fileURLWithPath: explicit))
        }

        candidates.append(homeDirectory.appendingPathComponent(".local/bin/agy"))
        candidates.append(URL(fileURLWithPath: "/opt/homebrew/bin/agy"))
        candidates.append(URL(fileURLWithPath: "/usr/local/bin/agy"))

        if let pathEnv = environment["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                let trimmed = dir.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    candidates.append(URL(fileURLWithPath: trimmed).appendingPathComponent("agy"))
                }
            }
        }

        for candidate in candidates {
            if fm.isExecutableFile(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    public static func defaultProfileDirectory(
        for accountID: UUID,
        appSupportBase: URL? = nil
    ) -> URL {
        let base = appSupportBase
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let shortID = String(accountID.uuidString.prefix(8)).lowercased()
        return base
            .appendingPathComponent("Cotaken", isDirectory: true)
            .appendingPathComponent("agy-profiles", isDirectory: true)
            .appendingPathComponent(shortID, isDirectory: true)
    }
}

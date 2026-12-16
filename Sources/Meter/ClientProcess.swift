import Darwin
import Foundation

struct ClientProfile {
    let provider: Provider
    let executable: URL
    let directory: URL
    let environment: [String: String]

    init(provider: Provider, root: URL, executable: URL? = nil) throws {
        self.provider = provider
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let paths = [
            "\(home)/.local/bin", "\(home)/.bun/bin", "\(home)/.npm-global/bin",
            "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"
        ]
        let candidates = paths.map { URL(filePath: $0).appending(path: provider.cli) }
        guard let program = executable ?? candidates.first(where: { fm.isExecutableFile(atPath: $0.path) })
        else { throw ClientError.missing(provider) }
        self.executable = program
        let profile = root.appending(path: provider.cli, directoryHint: .isDirectory)
        directory = root.appending(path: "Workspace", directoryHint: .isDirectory)
        do {
            for url in [root, profile, directory] {
                try fm.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            }
        } catch { throw ClientError.storage }
        var env = ProcessInfo.processInfo.environment.filter {
            ["HOME", "USER", "LOGNAME", "TMPDIR", "LANG", "LC_CTYPE"].contains($0.key)
        }
        env["PATH"] = paths.joined(separator: ":")
        env["HOME"] = home
        env["TERM"] = "xterm-256color"
        if provider == .claude {
            env["CLAUDE_CONFIG_DIR"] = profile.path
            env["CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN"] = "1"
            env["DISABLE_AUTOUPDATER"] = "1"
            env["DISABLE_TELEMETRY"] = "1"
        } else {
            env["CODEX_HOME"] = profile.path
        }
        environment = env
    }
}

@MainActor
final class ClientProcess {
    private let process = Process()
    private let input: FileHandle
    private let output: FileHandle
    private var buffer = Data()
    private let deadline: ContinuousClock.Instant

    init(_ profile: ClientProfile, _ arguments: [String], timeout: Duration, terminal: Bool = false) throws {
        deadline = .now + timeout
        process.executableURL = profile.executable
        process.arguments = arguments
        process.currentDirectoryURL = profile.directory
        process.environment = profile.environment
        if terminal {
            var master: Int32 = -1
            var slave: Int32 = -1
            var size = winsize(ws_row: 70, ws_col: 150, ws_xpixel: 0, ws_ypixel: 0)
            guard openpty(&master, &slave, nil, nil, &size) == 0 else { throw ClientError.unavailable }
            input = FileHandle(fileDescriptor: master, closeOnDealloc: true)
            output = input
            let child = FileHandle(fileDescriptor: slave, closeOnDealloc: true)
            process.standardInput = child
            process.standardOutput = child
            process.standardError = child
        } else {
            let stdin = Pipe()
            let stdout = Pipe()
            input = stdin.fileHandleForWriting
            output = stdout.fileHandleForReading
            process.standardInput = stdin
            process.standardOutput = stdout
            process.standardError = FileHandle.nullDevice
        }
        let fd = output.fileDescriptor
        guard fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK) == 0 else { throw ClientError.unavailable }
        _ = fcntl(input.fileDescriptor, F_SETNOSIGPIPE, 1)
        do { try process.run() } catch { throw ClientError.missing(profile.provider) }
        if terminal { try? (process.standardInput as? FileHandle)?.close() }
    }

    func close() {
        try? input.close()
        if output !== input { try? output.close() }
        guard process.isRunning else { return }
        process.terminate()
        Task { [process] in
            try? await Task.sleep(for: .seconds(1))
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
    }

    func write(_ data: Data) throws {
        try Task.checkCancellation()
        do { try input.write(contentsOf: data) } catch { throw ClientError.unavailable }
    }

    private func pump() throws -> Bool {
        try Task.checkCancellation()
        guard ContinuousClock.now < deadline else { throw ClientError.timedOut }
        var bytes = [UInt8](repeating: 0, count: 16384)
        while true {
            let count = Darwin.read(output.fileDescriptor, &bytes, bytes.count)
            if count < 0 {
                guard errno == EAGAIN || errno == EINTR || errno == EIO else { throw ClientError.unavailable }
                return process.isRunning
            }
            if count == 0 { return false }
            guard buffer.count + count <= 1_048_576 else { throw ClientError.unavailable }
            buffer.append(contentsOf: bytes.prefix(count))
        }
    }

    func line() async throws -> Data {
        while true {
            let running = try pump()
            if let index = buffer.firstIndex(of: 10) {
                let result = buffer[..<index]
                buffer.removeSubrange(...index)
                return Data(result)
            }
            guard running else { throw ClientError.unavailable }
            try await Task.sleep(for: .milliseconds(60))
        }
    }

    func run() async throws -> (Int32, Data) {
        while try pump() || process.isRunning {
            try await Task.sleep(for: .milliseconds(100))
        }
        return (process.terminationStatus, buffer)
    }

    func usagePanel() async throws -> [Limit] {
        var changed = ContinuousClock.now
        var outputCount = 0
        var rows: [Limit] = []
        while true {
            let running = try pump()
            if buffer.count != outputCount {
                changed = .now
                outputCount = buffer.count
                let text = ClaudePanel.plain(buffer)
                if text.contains("Choose the text style") || text.localizedCaseInsensitiveContains("trust the files")
                    || text.contains("Let’s get started") || text.contains("Quick safety check") {
                    throw ClientError.setup
                }
                rows = ClaudePanel.limits(text)
            }
            if !rows.isEmpty && (!running || changed.duration(to: .now) > .milliseconds(850)) { return rows }
            guard running else { throw ClientError.unavailable }
            try await Task.sleep(for: .milliseconds(150))
        }
    }
}

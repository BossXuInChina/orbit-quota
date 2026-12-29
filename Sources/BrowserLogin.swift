import AppKit

// Only the official login process gets a private "open" command. The CLI
// keeps ownership of its callback and credentials. No global handler changes.
enum SafariRoute {
    static func environment(directory: URL, base: [String:String]) throws -> [String:String] {
        let helper = directory.appendingPathComponent("open")
        guard directory.isFileURL, !directory.path.contains(":"),
              FileManager.default.isExecutableFile(atPath: helper.path),
              Bundle(path:"/Applications/Safari.app")?.bundleIdentifier == "com.apple.Safari",
              FileManager.default.isExecutableFile(atPath:"/Applications/Safari.app/Contents/MacOS/Safari")
        else { throw BrowserLogin.Failure.noSafari }
        var env = base
        env["PATH"] = directory.path + ":" + (base["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")
        env["BROWSER"] = "open"
        return env
    }
}

@MainActor final class BrowserLogin {
    enum Action: String { case login, logout }
    enum Failure: Error { case timeout, rejected, noSafari }
    private var process: Process?
    private let executable: () throws -> URL
    private let limit: Duration
    private let safariDirectory: URL?

    init(executable: @escaping () throws -> URL = OfficialCLI.executable, limit: Duration = .seconds(300),
         safariDirectory: URL? = Bundle.main.resourceURL?.appendingPathComponent("Safari")) {
        self.safariDirectory = safariDirectory
        self.executable = executable
        self.limit = limit
    }

    func stop() {
        if let child = process, child.isRunning { child.terminate() }
    }

    func perform(_ action: Action, home:URL? = nil) async throws {
        try Task.checkCancellation()
        guard process == nil else { throw Failure.rejected }
        let child = Process()
        child.executableURL = try executable()
        child.arguments = [action.rawValue]
        // Also preflight before a confirmed logout, so a missing browser
        // never causes an unnecessary sign-out. Don't change logout's PATH.
        guard let safariDirectory else { throw Failure.noSafari }
        let env = try SafariRoute.environment(directory:safariDirectory, base:ProcessInfo.processInfo.environment)
        if action == .login { child.environment = env }
        if let home { child.environment = env.merging(["HOME":home.path]) { _,new in new } }
        child.currentDirectoryURL = home ?? FileManager.default.homeDirectoryForCurrentUser
        child.standardInput = FileHandle.nullDevice
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        do { try child.run() } catch { throw Problem.missing }
        process = child
        defer { process = nil }
        let deadline = ContinuousClock.now.advanced(by: action == .login ? limit : .seconds(30))
        do {
            while child.isRunning {
                if ContinuousClock.now >= deadline { throw Failure.timeout }
                try await Task.sleep(for:.milliseconds(150))
            }
            try Task.checkCancellation()
        } catch {
            stop()
            // Only stop the login process this button launched, never an existing CLI session.
            for _ in 0..<10 where child.isRunning {
                await Task.detached { try? await Task.sleep(for:.milliseconds(100)) }.value
            }
            if child.isRunning { kill(child.processIdentifier, SIGKILL) }
            throw error
        }
        guard child.terminationReason == .exit, child.terminationStatus == 0 else { throw Failure.rejected }
    }
}

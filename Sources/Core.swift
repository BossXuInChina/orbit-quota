import Foundation
import SQLite3

enum Group: String, Codable, CaseIterable {
    // Preserve the stored identifier used by v1.0–1.4 snapshots and preferences.
    case antigravity = "Gemini", codex = "ChatGPT", grok = "Grok Bot"
    var productName:String { self == .antigravity ? "Antigravity" : rawValue }
    // Decode v1.0–1.2 snapshots without presenting the discontinued bucket.
    case legacy = "Claude / GPT"
    static let allCases: [Group] = [.antigravity,.codex,.grok]
}
enum Window: String, CaseIterable, Codable {
    case short = "5h", long = "weekly"
    var title: String { self == .short ? "5 小时" : "本周" }
}
struct Reading: Codable, Equatable {
    let group: Group
    let window: Window
    let remaining: Double
    let reset: Date?
    func expired(_ now: Date) -> Bool { reset.map { $0 <= now } ?? false }
    var percent: String {
        if remaining > 0 && remaining < 0.001 { return "<0.1%" }
        if remaining < 1 && remaining > 0.999 { return ">99.9%" }
        let val = (remaining * 1000).rounded() / 10
        return String(format: val == val.rounded() ? "%.0f%%" : "%.1f%%", val)
    }
}
struct Sample: Codable, Equatable {
    let email: String
    let date: Date
    let readings: [Reading]
    var plan: String? = nil
    var resetCount: Int? = nil
    var balance: String? = nil
    func value(_ group: Group, _ window: Window) -> Reading? {
        readings.first { $0.group == group && $0.window == window }
    }
}
enum Problem: String, Error {
    case missing = "找不到官方 agy，请检查安装位置"
    case login = "未确认登录，请在官方客户端检查登录状态"
    case unknown = "当前邮箱不在关注列表中，未查询额度"
    case changed = "查询中账号发生变化，已丢弃结果"
    case timeout = "官方查询超时，保留上次记录"
    case usage = "官方额度暂不可用，保留上次记录"
    case format = "未识别官方返回格式，保留上次记录"
    case storage = "本地记录无法读写，请检查磁盘空间和权限"
    case config = "请在设置中配置关注邮箱"
}
enum OfficialCLI {
    static func executable() throws -> URL {
        let files = [FileManager.default.homeDirectoryForCurrentUser.appending(path: ".local/bin/agy").path,
                     "/opt/homebrew/bin/agy", "/usr/local/bin/agy"]
        guard let path = files.first(where: FileManager.default.isExecutableFile(atPath:)) else { throw Problem.missing }
        return URL(fileURLWithPath: path)
    }
}

// Only these two read operations are available to the timer and quota probe.
enum Query: CaseIterable {
    case status, usage
    var args: [String] { self == .status ? ["login","--status"] : ["usage","--json"] }
    func run(home:URL? = nil) throws -> Data {
        try CLIReader.read(try OfficialCLI.executable(), args:args, status:self == .status, includeErrors:self == .status, home:home)
    }
}
enum CLIReader {
    static func read(_ executable:URL, args:[String], status:Bool, includeErrors:Bool = false, home:URL? = nil) throws -> Data {
        let proc = Process(), pipe = Pipe(), ended = DispatchSemaphore(value: 0)
        proc.executableURL = executable
        proc.arguments = args
        proc.currentDirectoryURL = home ?? FileManager.default.homeDirectoryForCurrentUser
        if let home { proc.environment = ProcessInfo.processInfo.environment.merging(["HOME":home.path]) { _,new in new } }
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = pipe
        proc.standardError = includeErrors ? pipe : FileHandle.nullDevice
        proc.terminationHandler = { _ in ended.signal() }
        do { try proc.run() } catch { throw Problem.missing }
        // Drain while the child is running. Never persist raw CLI output.
        let collector = BoundedOutput()
        let drained = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            while true {
                let data = pipe.fileHandleForReading.availableData
                if data.isEmpty { break }
                collector.add(data)
            }
            drained.signal()
        }
        if ended.wait(timeout: .now() + 35) == .timedOut {
            if proc.isRunning { proc.terminate() }
            if ended.wait(timeout: .now() + 3) == .timedOut && proc.isRunning { kill(proc.processIdentifier, SIGKILL) }
            throw Problem.timeout
        }
        guard drained.wait(timeout: .now() + 2) == .success else { throw Problem.timeout }
        let output = collector.data
        guard proc.terminationStatus == 0 else {
            if String(decoding: output, as: UTF8.self).lowercased().contains("deadline exceeded") { throw Problem.timeout }
            throw status ? Problem.login : Problem.usage
        }
        return output
    }
}
// One writer, read only after the drain semaphore has signalled.
private final class BoundedOutput: @unchecked Sendable {
    var data = Data()
    func add(_ chunk: Data) { if data.count < 512*1024 { data.append(chunk) } }
}

enum Probe {
    static func identity(_ data: Data) throws -> String {
        let line = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let match = line.wholeMatch(of: /^Signed in as ([^\s@]+@[^\s@]+) \(Google OAuth\)\.?$/) else { throw Problem.login }
        return String(match.1).lowercased()
    }
    private struct Reply: Decodable {
        struct Command: Decodable {
            struct Info: Decodable {
                struct Family: Decodable {
                    struct Bucket: Decodable {
                        let id: String
                        let window: String
                        let remaining_fraction: Double?
                        let reset_time: String?
                    }
                    let buckets: [Bucket]
                }
                let groups: [Family]
            }
            let name: String
            let data: Info
        }
        let command: Command
        let status: String
    }
    static func parse(_ data: Data) throws -> [Reading] {
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data),
              reply.status == "SUCCESS", reply.command.name == "usage" else { throw Problem.format }
        let iso = ISO8601DateFormatter(), ms = ISO8601DateFormatter()
        ms.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
        var values: [Reading] = []
        for b in reply.command.data.groups.flatMap(\.buckets) {
            guard let w = Window(rawValue: b.window) else { continue }
            let g: Group
            if b.id == "gemini-" + w.rawValue { g = .antigravity }
            else { continue }
            guard let fraction = b.remaining_fraction else { continue }
            guard (0...1).contains(fraction), !values.contains(where: { $0.group == g && $0.window == w }) else { throw Problem.format }
            var date: Date?
            if let time = b.reset_time, !time.isEmpty {
                date = iso.date(from: time) ?? ms.date(from: time)
                if date == nil { throw Problem.format }
            }
            values.append(Reading(group: g, window: w, remaining: fraction, reset: date))
        }
        guard !values.isEmpty else { throw Problem.format }
        return values
    }
    static func measure(allowed: [String], run: (Query) throws -> Data = { try $0.run() }) throws -> Sample {
        let email = try identity(run(.status))
        guard allowed.contains(email) else { throw Problem.unknown }
        let readings = try parse(run(.usage))
        let measured = Date()
        guard try identity(run(.status)) == email else { throw Problem.changed }
        return Sample(email: email, date: measured, readings: readings)
    }
}

final class Archive {
    private var db: OpaquePointer?
    private static let dataDirectory = "OrbitQuotaTrial"
    static let folder = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/\(dataDirectory)")
    init(memory: Bool = false) throws {
        if !memory {
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        }
        let name = memory ? ":memory:" : Self.folder.appending(path: "quota.sqlite").path
        guard sqlite3_open(name, &db) == SQLITE_OK else { throw Problem.storage }
        sqlite3_busy_timeout(db, 1200)
        try exec("CREATE TABLE IF NOT EXISTS samples (email TEXT NOT NULL, time REAL NOT NULL, payload BLOB NOT NULL, PRIMARY KEY(email,time))")
    }
    deinit { sqlite3_close(db) }
    private func exec(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw Problem.storage }
    }
    private func prepare(_ sql: String) throws -> OpaquePointer {
        var row: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &row, nil) == SQLITE_OK, let row else { throw Problem.storage }
        return row
    }
    func add(_ s: Sample) throws {
        let data = try JSONEncoder().encode(s)
        let row = try prepare("INSERT OR REPLACE INTO samples VALUES(?,?,?)")
        defer { sqlite3_finalize(row) }
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(row, 1, s.email, -1, copy)
        sqlite3_bind_double(row, 2, s.date.timeIntervalSince1970)
        _ = data.withUnsafeBytes { sqlite3_bind_blob(row, 3, $0.baseAddress, Int32(data.count), copy) }
        guard sqlite3_step(row) == SQLITE_DONE else { throw Problem.storage }
        try exec("DELETE FROM samples WHERE time < strftime('%s','now','-30 days') AND time NOT IN (SELECT max(time) FROM samples GROUP BY email)")
    }
    func history() throws -> [String:[Sample]] {
        let row = try prepare("SELECT payload FROM samples ORDER BY time DESC")
        defer { sqlite3_finalize(row) }
        var result: [String:[Sample]] = [:]
        while true {
            let code = sqlite3_step(row)
            if code == SQLITE_DONE { return result }
            guard code == SQLITE_ROW, let bytes = sqlite3_column_blob(row,0) else { throw Problem.storage }
            let data = Data(bytes: bytes,count: Int(sqlite3_column_bytes(row,0)))
            let item = try JSONDecoder().decode(Sample.self, from: data)
            result[item.email,default:[]].append(item)
        }
    }
    func clear() throws { try exec("PRAGMA secure_delete=ON; DELETE FROM samples; VACUUM;") }
}

func threshold(_ item: Reading, previous: Reading?, lastDate: Date?, now: Date) -> Int? {
    guard !item.expired(now) else { return nil }
    let samePeriod = previous?.expired(now) == false && (lastDate ?? .distantPast) <= now
    let old = samePeriod ? (previous?.remaining ?? 1) : 1
    return [5,10,20].first { old > Double($0)/100 && item.remaining <= Double($0)/100 }
}

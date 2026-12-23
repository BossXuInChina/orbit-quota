import Foundation

// Grok Build 2.0.21 accepts a non-interactive plan query. A session ID would
// change the command into a token/cost report, so the arguments are fixed.
enum GrokProbe {
    static let executable = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/grok")
    enum Command {
        case identity, usage
        var args: [String] { self == .identity ? ["whoami","--format","json"] : ["usage","--json"] }
        func read() throws -> Data {
            try CLIReader.read(GrokProbe.executable,args:args,status:self == .identity)
        }
    }
    struct Account:Decodable, Equatable {
        let email:String
        let userId:Int64
    }
    private struct Identity:Decodable {
        let status:String
        let isAuthenticated:Bool
        let userInfo:Account?
    }
    private struct Limit:Decodable {
        let status:String
        let plan:String
        let period:String
        let usedPercent:Double
        let resetsAt:String
        let partialFailure:String?
    }
    static func identity(_ data:Data) throws -> Account {
        guard let d = try? JSONDecoder().decode(Identity.self,from:data),
              d.isAuthenticated, d.status == "authenticated", let account = d.userInfo,
              account.email.wholeMatch(of:/^[^\s@]+@[^\s@]+$/) != nil else { throw Problem.login }
        return account
    }
    static func measure(run:(Command) throws -> Data = { try $0.read() }) throws -> Sample {
        let before = try identity(run(.identity))
        let data = try run(.usage)
        let now = Date()
        guard before == (try identity(run(.identity))) else { throw Problem.changed }
        let iso = ISO8601DateFormatter(), ms = ISO8601DateFormatter()
        ms.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
        guard let q = try? JSONDecoder().decode(Limit.self,from:data),
              q.status == "ok", q.period == "weekly", q.partialFailure == nil,
              !q.plan.isEmpty, (0...100).contains(q.usedPercent),
              let reset = iso.date(from:q.resetsAt) ?? ms.date(from:q.resetsAt),
              reset > now, reset.timeIntervalSince(now) <= 8*86400 else { throw Problem.format }
        let value = Reading(group:.grok,window:.long,remaining:(100-q.usedPercent)/100,reset:reset)
        return Sample(email:"grok-cli:"+before.email.lowercased(),date:now,readings:[value],plan:q.plan)
    }
    static func message(_ error:Error) -> String {
        switch error as? Problem {
        case .login: return "请先在终端执行 grok login"
        case .missing: return "未找到 Grok Build CLI"
        case .changed: return "Grok 账号发生变化，请刷新"
        case .format: return "未获取到有效的个人周额度"
        case .timeout: return "Grok 查询超时，请稍后刷新"
        default: return "Grok 查询失败，请稍后刷新"
        }
    }
}

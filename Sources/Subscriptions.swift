import Foundation

enum SubscriptionError: String, Error {
    case missing = "未找到 Codex CLI"
    case signIn = "请先在 Codex 中使用 ChatGPT 登录"
    case unavailable = "暂时未能获取 Codex 额度，请稍后刷新"
    case wrongPlan = "请在 Codex Plus 登录 Plus 账号"
    case changed = "查询期间账号或套餐有变，已丢弃结果"
    case format = "未返回支持的额度窗口"
    case timeout = "Codex 查询超时，未更新记录"
}

extension Sample {
    var displayAccount: String {
        if email.hasPrefix("grok-cli:") { return String(email.dropFirst("grok-cli:".count)) }
        if email.hasPrefix("codex-plus:") { return String(email.dropFirst("codex-plus:".count)) }
        return email.hasPrefix("codex:") ? String(email.dropFirst(6)) : email
    }

}

enum CodexProbe {
    struct Identity: Equatable {
        let email: String
        let plan: String
        init(_ reply: [String:Any]) throws {
            guard let a = reply["account"] as? [String:Any], a["type"] as? String == "chatgpt",
                  let e = a["email"] as? String, e.contains("@") else { throw SubscriptionError.signIn }
            email = e.lowercased()
            plan = a["planType"] as? String ?? ""
        }
    }
    static func parse(_ reply: [String:Any], before: Identity, after: Identity, date:Date, plus:Bool = false) throws -> Sample {
        guard before == after else { throw SubscriptionError.changed }
        if plus && before.plan.lowercased() != "plus" { throw SubscriptionError.wrongPlan }
        let families = reply["rateLimitsByLimitId"] as? [String:Any]
        guard let limits = (families?["codex"] ?? reply["rateLimits"]) as? [String:Any],
              (limits["limitId"] as? String ?? "codex") == "codex" else { throw SubscriptionError.format }
        var items = [Reading]()
        for key in ["primary","secondary"] {
            guard let b = limits[key] as? [String:Any] else { continue }
            let w: Window
            switch b["windowDurationMins"] as? Int {
            case 300: w = .short
            case 10080: w = .long
            default: continue
            }
            guard let used = b["usedPercent"] as? NSNumber,
                  CFGetTypeID(used) != CFBooleanGetTypeID(), (0...100).contains(used.doubleValue),
                  !items.contains(where: { $0.window == w }) else { throw SubscriptionError.format }
            let reset = (b["resetsAt"] as? NSNumber).map { Date(timeIntervalSince1970:$0.doubleValue) }
            items.append(Reading(group:.codex,window:w,remaining:(100-used.doubleValue)/100,reset:reset))
        }
        guard !items.isEmpty else { throw SubscriptionError.format }
        let resets = reply["rateLimitResetCredits"] as? [String:Any]
        let credits = limits["credits"] as? [String:Any]
        var sample = Sample(email:(plus ? "codex-plus:" : "codex:")+before.email,date:date,readings:items)
        sample.plan = before.plan
        sample.resetCount = resets?["availableCount"] as? Int
        if credits?["hasCredits"] as? Bool == true, let balance = credits?["balance"] as? String,
           Double(balance) != nil { sample.balance = balance }
        return sample
    }

    // Dedicated stdio process. Only the documented read methods, no thread or model calls.
    static let plusHome = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex-plus")
    static func read(plus:Bool = false) throws -> Sample {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let dirs = [".homebrew/bin",".local/bin",".npm-global/bin"].map { home.appendingPathComponent($0).path }
                    + ["/opt/homebrew/bin","/usr/local/bin","/Applications/Codex.app/Contents/Resources"]
        guard let path = dirs.map({ $0 + "/codex" }).first(where:fm.isExecutableFile(atPath:)) else {
            throw SubscriptionError.missing
        }
        let child = Process(), input = Pipe(), output = Pipe()
        child.executableURL = URL(fileURLWithPath:path)
        child.arguments = ["app-server","--listen","stdio://"]
        child.currentDirectoryURL = home
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = (dirs + ["/usr/bin","/bin","/usr/sbin","/sbin"]).joined(separator:":")
        let directory = plus ? plusHome : home.appendingPathComponent(".codex")
        if plus && !fm.fileExists(atPath:directory.appendingPathComponent("auth.json").path) {
            throw SubscriptionError.signIn
        }
        env["CODEX_HOME"] = directory.path
        // Match T3's shared session index without sharing the Plus login.
        let primary = home.appendingPathComponent(".codex")
        if plus && directory.appendingPathComponent("sessions").resolvingSymlinksInPath().path ==
            primary.appendingPathComponent("sessions").resolvingSymlinksInPath().path {
            env["CODEX_SQLITE_HOME"] = primary.path
        }
        env.removeValue(forKey:"OPENAI_API_KEY")
        env.removeValue(forKey:"CODEX_API_KEY")
        child.environment = env
        child.standardInput = input
        child.standardOutput = output
        child.standardError = FileHandle.nullDevice
        try child.run()
        let writer = input.fileHandleForWriting, reader = output.fileHandleForReading
        // A CLI that exits between requests must not terminate the menu bar app.
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
        defer {
            try? writer.close()
            for _ in 0..<15 where child.isRunning { Thread.sleep(forTimeInterval:0.02) }
            if child.isRunning { child.terminate() }
            try? reader.close()
        }
        let deadline = ProcessInfo.processInfo.systemUptime + 25
        var buffer = Data()
        func send(_ obj: [String:Any]) throws {
            var data = try JSONSerialization.data(withJSONObject: obj)
            data.append(10)
            try writer.write(contentsOf:data)
        }
        func request(_ id:Int, _ method:String, _ params:[String:Any]? = nil) throws -> [String:Any] {
            var message:[String:Any] = ["id":id,"method":method]
            if let params { message["params"] = params }
            try send(message)
            while ProcessInfo.processInfo.systemUptime < deadline {
                if let end = buffer.firstIndex(of:10) {
                    let line = buffer[..<end]
                    buffer.removeSubrange(...end)
                    guard let packet = try? JSONSerialization.jsonObject(with:line) as? [String:Any],
                          packet["id"] as? Int == id, packet["method"] == nil else { continue }
                    guard let result = packet["result"] as? [String:Any] else { throw SubscriptionError.unavailable }
                    return result
                }
                var fd = pollfd(fd:reader.fileDescriptor,events:Int16(POLLIN),revents:0)
                let status = poll(&fd,1,250)
                if status == 0 || (status < 0 && errno == EINTR) { continue }
                guard status > 0, fd.revents & Int16(POLLIN) != 0 else { throw SubscriptionError.unavailable }
                var bytes = [UInt8](repeating:0,count:8192)
                let count = Darwin.read(reader.fileDescriptor,&bytes,bytes.count)
                guard count > 0, buffer.count + count < 1048576 else { throw SubscriptionError.unavailable }
                buffer.append(contentsOf:bytes.prefix(count))
            }
            throw SubscriptionError.timeout
        }
        _ = try request(1,"initialize",["clientInfo":["name":"orbit_quota","title":"Orbit Quota","version":"1.6.20"]])
        try send(["method":"initialized"])
        let first = try Identity(request(2,"account/read",["refreshToken":false]))
        let result = try request(3,"account/rateLimits/read")
        let second = try Identity(request(4,"account/read",["refreshToken":false]))
        return try parse(result,before:first,after:second,date:Date(),plus:plus)
    }
}

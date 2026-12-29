import AppKit
import SwiftUI
import UserNotifications

@MainActor final class Monitor: ObservableObject {
    @Published var history: [String:[Sample]] = [:]
    @Published private(set) var codexBusy = false
    @Published private(set) var plusWarning: String?
    var plusSample: Sample? { latestKey("codex-plus:").flatMap { history[$0]?.first } }
    var hasPlus: Bool { plusSample != nil || (!preview && FileManager.default.fileExists(atPath:CodexProbe.plusHome.path)) }
    @Published private(set) var codexWarning: String?
    @Published private(set) var grokBusy = false
    @Published private(set) var grokWarning: String?
    @Published var t3Email: String?
    @Published var linked = Set<String>()
    @Published var failedProfiles = Set<String>()
    @Published var switching: String?
    private func collectProfiles(includeAll:Bool = false) async {
        applyProfiles(await queryProfiles(includeAll:includeAll))
    }
    private func applyProfiles(_ result:([Sample],Set<String>)) {
        var connected = Set<String>()
        for sample in result.0 where accounts.contains(sample.email) && sample.email != current {
            connected.insert(sample.email)
            if !record(sample) { warning = Problem.storage.rawValue }
        }
        failedProfiles = result.1.subtracting([current ?? ""])
        linked = connected
        t3Email = Self.t3Status()
        now = Date()
    }
    private var profiles: [String:String] = [:]
    private static let support = FileManager.default.homeDirectoryForCurrentUser.appending(path:"Library/Application Support/OrbitQuotaTrial")
    nonisolated static var syncInstalled: Bool {
        let script = FileManager.default.homeDirectoryForCurrentUser.appending(path:".local/lib/orbit-agy-sync/select_t3.py")
        return FileManager.default.isReadableFile(atPath:script.path)
    }
    nonisolated static func t3Status() -> String? {
        guard syncInstalled else { return nil }
        let base = FileManager.default.homeDirectoryForCurrentUser
        let url = base.appending(path:".t3/userdata/settings.json")
        guard let data = try? Data(contentsOf:url),
              let json = try? JSONSerialization.jsonObject(with:data) as? [String:Any],
              let providers = json["providerInstances"] as? [String:[String:Any]],
              let cfg = providers["antigravity_agy_sync"], cfg["enabled"] as? Bool == true,
              let name = cfg["displayName"] as? String, name.hasPrefix("Agy Sync · ") else { return nil }
        return String(name.dropFirst("Agy Sync · ".count))
    }
    private func homeFor(_ email:String) -> URL? {
        guard let name = profiles[email], name.hasPrefix("agy-"), !name.contains("/") else { return nil }
        let url = Self.support.appending(path:name)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath:url.path),
              attrs[.type] as? FileAttributeType == .typeDirectory,
              attrs[.ownerAccountID] as? Int == Int(getuid()),
              let mode = attrs[.posixPermissions] as? Int, mode & 0o077 == 0 else { return nil }
        return url
    }
    private func queryProfiles(includeAll:Bool) async -> ([Sample],Set<String>) {
        guard !preview else { return ([],[]) }
        var failures = Set<String>()
        var results = [Sample]()
        await withTaskGroup(of:(String,Sample?).self) { group in
            for email in accounts where (includeAll || email != current) && profiles[email] != nil {
                guard let home = homeFor(email) else { failures.insert(email); continue }
                group.addTask {
                    let sample = try? Probe.measure(allowed:[email],run:{ try $0.run(home:home) })
                    return (email,sample)
                }
            }
            for await (email,sample) in group where accounts.contains(email) {
                if let sample {
                    results.append(sample)
                } else { failures.insert(email) }
            }
        }
        return (results,failures)
    }
    func linkProfile(_ email:String) {
        guard !preview, !busy, accounts.contains(email), let browser else { return }
        let name = "agy-" + UUID().uuidString
        let home = Self.support.appending(path:name)
        busy = true
        phase = .browser
        warning = nil
        switchMessage = nil
        loginTask = Task {
            defer { busy = false; phase = .idle; loginTask = nil; now = Date() }
            do {
                try FileManager.default.createDirectory(at:home,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
                try await browser.perform(.login,home:home)
                phase = .verifying
                let actual = try await Task.detached { try Probe.identity(Query.status.run(home:home)) }.value
                guard actual == email else { warning = "所选邮箱不符，未关联该账号"; return }
                profiles[email] = name
                defaults.set(profiles,forKey:"googleHomes")
                await collectProfiles()
                if linked.contains(email) { switchMessage = "已连接 " + alias(email) }
                else { warning = "已授权，额度暂时无法读取" }
            } catch { warning = "未完成独立授权，请关闭登录页后重试" }
        }
    }
    func useT3(_ email:String) {
        guard Self.syncInstalled, !preview, !busy, accounts.contains(email), email == current || linked.contains(email) else { return }
        guard let name = email == current ? "main" : homeFor(email)?.lastPathComponent else { return }
        busy = true
        switching = email
        warning = nil
        switchMessage = nil
        Task {
            defer { busy = false; switching = nil; now = Date() }
            let success = await Task.detached {
                let task = Process()
                let path = FileManager.default.homeDirectoryForCurrentUser.appending(path:".local/lib/orbit-agy-sync/select_t3.py")
                task.executableURL = URL(fileURLWithPath:"/usr/bin/python3")
                task.arguments = ["-IB",path.path,name,email]
                task.standardInput = FileHandle.nullDevice
                task.standardOutput = FileHandle.nullDevice
                task.standardError = FileHandle.nullDevice
                do { try task.run(); task.waitUntilExit(); return task.terminationStatus == 0 }
                catch { return false }
            }.value
            t3Email = Self.t3Status()
            if success && t3Email == email { switchMessage = "T3 新任务使用 " + alias(email) }
            else { warning = "T3 切换未确认，请检查 Agy Sync 登录" }
        }
    }
    @Published var current: String?
    @Published var busy = false
    enum SignInPhase { case idle, signingOut, browser, verifying }
    @Published private(set) var phase: SignInPhase = .idle
    @Published private(set) var switchMessage: String?
    @Published private(set) var offerRelogin = false
    private let browser: BrowserLogin?
    var loginIdentity: @Sendable () throws -> String = { try Probe.identity(Query.status.run()) }
    var onVerifiedLogin: ((String) -> Void)?
    private var loginTask: Task<Void,Never>?
    private let measure: @Sendable ([String]) throws -> Sample
    @Published var warning: String?
    @Published var notice: String?
    @Published var panelOpen = false
    @Published var page = "home"
    @Published var now = Date()
    @Published var accounts: [String] = [] {
        didSet { if !preview { defaults.set(accounts, forKey:"accounts") } }
    }
    @Published var interval = 30 {
        didSet { if !preview { defaults.set(interval, forKey: "minutes"); next = Date().addingTimeInterval(Double(interval*60)); codexNext = next; grokNext = next } }
    }
    @Published var notifications = false {
        didSet { if !preview { defaults.set(notifications, forKey:"notify") } }
    }
    @Published var group = Group.antigravity {
        didSet { if !preview {
                defaults.set(group.rawValue, forKey:"family")
                if group == .grok && interval > 0 && Date().timeIntervalSince(grokAttempt) > 300 { refreshGrok() }
                if group == .codex && interval > 0 && Date().timeIntervalSince(codexAttempt) > 300 { refreshCodex() }
            } }
    }
    @Published var bar = 1 {
        didSet { if !preview { defaults.set(bar, forKey:"bar") } }
    }
    private let defaults = UserDefaults.standard
    private let preview: Bool
    private var archive: Archive?
    private var next = Date.distantPast
    private var lastAttempt = Date.distantPast
    private var plusSignedIn: Bool {
        FileManager.default.fileExists(atPath:CodexProbe.plusHome.appendingPathComponent("auth.json").path)
    }
    private var lastPlusLoginState = false
    private var codexNext = Date.distantPast
    private var codexAttempt = Date.distantPast
    private var grokNext = Date.distantPast
    private var grokAttempt = Date.distantPast
    private func latestKey(_ prefix:String) -> String? {
        history.values.compactMap { $0.first }.filter { $0.email.hasPrefix(prefix) }.max { $0.date < $1.date }?.email
    }
    var codexKey: String? { latestKey("codex:") }
    var grokKey: String? { latestKey("grok-cli:") }
    var canReadGrok: Bool { !grokBusy && now.timeIntervalSince(grokAttempt) >= 15 }
    var selectedSample: Sample? { menuSample(group) }
    var canReadCodex: Bool { !codexBusy && now.timeIntervalSince(codexAttempt) >= 15 }
    var showUsage: (() -> Void)?
    var activeBusy: Bool { busy || codexBusy || grokBusy }
    private var lastManual = Date.distantPast
    var canRefreshAll: Bool { !activeBusy && page != "confirm" && now.timeIntervalSince(lastManual) >= 15 }
    func refreshAll() {
        guard !preview, canRefreshAll else { return }
        openingRefresh?.cancel()
        lastManual = Date()
        refresh(manual:true)
        refreshCodex(manual:true)
        refreshGrok(manual:true)
    }
    var activeWarning: String? {
        switch group {
        case .grok: return grokWarning
        case .codex: return codexWarning
        default: return warning
        }
    }
    private var timer: Timer?
    private var openingRefresh: Task<Void,Never>?
    private var lastVerified: String?
    var canRefresh: Bool { page != "confirm" && !busy && !accounts.isEmpty && now.timeIntervalSince(lastAttempt) >= 15 }
    var ordered: [String] { accounts }
    init(preview: Bool = false, browser: BrowserLogin? = nil,
         measure: @escaping @Sendable ([String]) throws -> Sample = { try Probe.measure(allowed:$0) }) {
        self.browser = browser ?? (preview ? nil : BrowserLogin())
        self.measure = measure
        self.preview = preview
        if preview { return }
        profiles = defaults.dictionary(forKey:"googleHomes") as? [String:String] ?? [:]
        t3Email = Self.t3Status()
        accounts = defaults.stringArray(forKey:"accounts") ?? []
        interval = defaults.object(forKey:"minutes") as? Int ?? 0
        bar = defaults.object(forKey:"bar") as? Int ?? 1
        notifications = defaults.bool(forKey:"notify")
        group = Group.allCases.first { $0.rawValue == defaults.string(forKey:"family") } ?? .antigravity
        do {
            let local = try Archive()
            archive = local
            history = try local.history()
        } catch { warning = Problem.storage.rawValue }
        if accounts.isEmpty && group == .antigravity { page = "prefs" }
    }
    func start() {
        guard !preview else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats:true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.now = Date()
                if self.interval > 0 && self.now >= self.next && self.canRefresh { self.refresh() }
                if self.interval > 0 && self.now >= self.grokNext && self.canReadGrok { self.refreshGrok() }
                if self.interval > 0 && self.canReadCodex &&
                    (self.now >= self.codexNext || self.lastPlusLoginState != self.plusSignedIn) {
                    self.refreshCodex()
                }
            }
        }
        if interval > 0 { refresh(); refreshCodex(); refreshGrok() }
    }
    func appeared() {
        if !preview { t3Email = Self.t3Status() }
        now = Date()
        // Leave time to press the switch button before a refresh-on-open starts.
        openingRefresh?.cancel()
        if group == .grok && interval > 0 && now.timeIntervalSince(grokAttempt) > 300 { refreshGrok() }
        if group == .codex && interval > 0 && now.timeIntervalSince(codexAttempt) > 300 { refreshCodex() }
        guard group == .antigravity && interval > 0 && canRefresh && now.timeIntervalSince(lastAttempt) > 300 else { return }
        openingRefresh = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(3)) } catch { return }
            guard let self, self.interval > 0, self.page == "home", self.group == .antigravity else { return }
            self.refresh()
        }
    }
    func refreshCodex(manual:Bool = false) {
        guard !preview, !codexBusy, manual || canReadCodex else { return }
        lastPlusLoginState = plusSignedIn
        codexBusy = true
        codexAttempt = Date()
        codexNext = codexAttempt.addingTimeInterval(Double(interval*60))
        Task {
            defer { codexBusy = false; now = Date() }
            let dual = hasPlus
            async let primary = Self.queryCodex(plus:false)
            async let other = Self.queryCodex(plus:true, enabled:dual)
            codexWarning = saveCodex(await primary)
            plusWarning = saveCodex(await other)
        }
    }
    nonisolated private static func queryCodex(plus:Bool, enabled:Bool = true) async -> Result<Sample,SubscriptionError>? {
        guard enabled else { return nil }
        return await Task.detached(priority:.utility) {
            do { return .success(try CodexProbe.read(plus:plus)) }
            catch { return .failure(error as? SubscriptionError ?? .unavailable) }
        }.value
    }
    private func saveCodex(_ result:Result<Sample,SubscriptionError>?) -> String? {
        switch result {
        case .success(let sample): return record(sample) ? nil : Problem.storage.rawValue
        case .failure(let error): return error.rawValue
        case nil: return nil
        }
    }
    func refreshGrok(manual:Bool = false) {
        guard !preview, !grokBusy, manual || canReadGrok else { return }
        grokBusy = true
        grokAttempt = Date()
        grokNext = grokAttempt.addingTimeInterval(Double(interval*60))
        Task {
            defer { grokBusy = false; now = Date() }
            do {
                let result = try await Task.detached(priority:.utility) { try GrokProbe.measure() }.value
                grokWarning = record(result) ? nil : Problem.storage.rawValue
            } catch { grokWarning = GrokProbe.message(error) }
        }
    }
    private func record(_ sample: Sample) -> Bool {
        let old = history[sample.email]?.first
        var entries = history[sample.email] ?? []
        entries.removeAll { sample.date.timeIntervalSince($0.date) > 30*86400 }
        entries.insert(sample,at:0)
        history[sample.email] = entries
        if notifications { alert(sample, previous:old) }
        if preview { return true }
        guard let archive else { return false }
        do { try archive.add(sample); return true } catch { return false }
    }
    func refresh(manual:Bool = false) {
        guard !preview, !busy, !accounts.isEmpty, manual || canRefresh else { return }
        busy = true
        switchMessage = nil
        Task {
            async let independent = queryProfiles(includeAll:true)
            await collect(afterLogin:false)
            applyProfiles(await independent)
            busy = false
        }
    }

    // Called exclusively by the manual button or the explicit sign-out confirmation.
    func switchAccount(signOutFirst: Bool = false) {
        guard let browser, !busy, !accounts.isEmpty, !signOutFirst || (offerRelogin && page == "confirm") else { return }
        openingRefresh?.cancel()
        page = "home"
        warning = nil
        switchMessage = nil
        offerRelogin = false
        busy = true
        phase = signOutFirst ? .signingOut : .browser
        lastVerified = current ?? lastVerified
        current = nil
        loginTask = Task {
            defer {
                now = Date()
                next = now.addingTimeInterval(Double(interval*60))
                phase = .idle
                busy = false
                loginTask = nil
            }
            do {
                if signOutFirst {
                    try await browser.perform(.logout)
                    phase = .browser
                }
                try await browser.perform(.login)
                phase = .verifying
                let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "完成登录并重新打开 Antigravity")
                defer { ProcessInfo.processInfo.endActivity(activity) }
                let readIdentity = loginIdentity
                let email = try await Task.detached(priority:.userInitiated) { try readIdentity() }.value
                try Task.checkCancellation()
                guard accounts.contains(email) else { throw Problem.unknown }
                onVerifiedLogin?(email)
                let restart = Task { @MainActor in
                    self.preview ? nil : await self.refreshClients(email)
                }
                await collect(afterLogin:true)
                if let issue = await restart.value { warning = issue }
                await collectProfiles()
            } catch {
                if error is CancellationError { warning = "已停止等待，请关闭 Safari 授权页并刷新确认账号" }
                else if let problem = error as? Problem { warning = problem.rawValue }
                else if case BrowserLogin.Failure.noSafari = error { warning = "Safari 或登录组件不可用，请检查安装" }
                else if case BrowserLogin.Failure.timeout = error { warning = "授权已超时，请关闭 Safari 授权页后重试" }
                else if phase == .signingOut { warning = "未能确认退出，已停止。请刷新核对账号" }
                else { warning = "未完成授权，请检查 Safari 或刷新核对账号" }
                if case BrowserLogin.Failure.rejected = error { offerRelogin = !signOutFirst }
            }
        }
    }
    // Only after the user completed login and the CLI verified the selected email.
    private func refreshClients(_ email: String) async -> String? {
        let folder = FileManager.default.homeDirectoryForCurrentUser.appending(path:".local/lib/orbit-agy-sync")
        var issue: String?
        if FileManager.default.fileExists(atPath:folder.appending(path:"reload_sync.py").path) {
            do {
                try Data(email.utf8).write(to:folder.appending(path:"login-pending"),options:.atomic)
                let task = Process()
                task.executableURL = URL(fileURLWithPath:"/bin/launchctl")
                task.arguments = ["kickstart","gui/\(getuid())/local.orbitquota.agy-sync-label"]
                try task.run()

            } catch { issue = "已登录，未能通知 Agy Sync" }
        }
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier:"com.google.antigravity").first else { return issue }
        let result = await Self.reopen(app)
        return result ?? issue
    }

    static func reopen(_ app: NSRunningApplication) async -> String? {
        guard let url = app.bundleURL, let id = app.bundleIdentifier, app.terminate()
        else { return "已登录，请手动重启 Antigravity" }
        let deadline = ContinuousClock.now.advanced(by:.seconds(60))
        while !app.isTerminated {
            if ContinuousClock.now >= deadline { return "Antigravity 尚未退出，请手动重启" }
            try? await Task.sleep(for:.milliseconds(150))
        }
        // Electron may still be releasing the single-instance lock after termination.
        for delay in [500, 1500] {
            try? await Task.sleep(for:.milliseconds(delay))
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            guard let opened = try? await NSWorkspace.shared.openApplication(at:url,configuration:config)
            else { continue }
            try? await Task.sleep(for:.milliseconds(1200))
            if opened.bundleIdentifier == id && opened.processIdentifier != app.processIdentifier && !opened.isTerminated {
                opened.activate(options:[])
                return nil
            }
        }
        return "Antigravity 未能重新打开，请手动启动"
    }
    func cancelLogin() {
        guard phase == .browser else { return }
        loginTask?.cancel()
    }
    func shutdown() {
        loginTask?.cancel()
        browser?.stop()
    }
    private func collect(afterLogin: Bool) async {
        lastAttempt = Date()
        now = lastAttempt
        next = now.addingTimeInterval(Double(interval*60))
        let list = accounts, query = measure
        defer { now = Date() }
        do {
            let sample = try await Task.detached(priority:.utility) { try query(list) }.value
            guard accounts.contains(sample.email) else { throw Problem.changed }
            current = sample.email
            if afterLogin {
                offerRelogin = lastVerified == sample.email
                switchMessage = offerRelogin ? "仍是原账号，额度已更新" : "已核对登录邮箱并更新额度"
            }
            if !afterLogin { offerRelogin = false }
            lastVerified = sample.email
            warning = record(sample) ? nil : "本次数据仅在内存中，历史记录写入失败"
        } catch {
            current = nil
            warning = (error as? Problem ?? .usage).rawValue
        }
    }
    func clear() {
        guard !busy && !codexBusy && !grokBusy else { return }
        do {
            guard let archive else { throw Problem.storage }
            try archive.clear()
            current = nil; history = [:]; warning = nil; codexWarning = nil; plusWarning = nil; grokWarning = nil; lastVerified = nil; switchMessage = nil; offerRelogin = false; notice = "已清除本地额度记录"
        } catch { notice = Problem.storage.rawValue }
    }
    func request(_ enable: Bool) {
        guard enable else { notifications = false; notice = nil; return }
        Task {
            do {
                let ok = try await UNUserNotificationCenter.current().requestAuthorization(options:[.alert])
                notifications = ok
                notice = ok ? nil : "通知未获允许，请在系统设置中开启"
            } catch { notifications = false; notice = "通知不可用，请检查系统设置" }
        }
    }
    private func alert(_ sample: Sample, previous: Sample?) {
        let lines = sample.readings.compactMap { reading -> String? in
            guard threshold(reading, previous: previous?.value(reading.group,reading.window),
                            lastDate:previous?.date, now:sample.date) != nil else { return nil }
            return "\(reading.group.productName) · \(reading.window.title)剩余 \(reading.percent)"
        }
        guard !lines.isEmpty else { return }
        let content = UNMutableNotificationContent()
        content.title = "\(alias(sample.displayAccount)) 额度提醒"
        content.body = lines.joined(separator:"\n")
        let request = UNNotificationRequest(identifier:"quota." + alias(sample.email),content:content,trigger:nil)
        UNUserNotificationCenter.current().add(request,withCompletionHandler:nil)
    }
}
func alias(_ email: String) -> String {
    let name = email.split(separator:"@").first.map(String.init) ?? email
    return name
}

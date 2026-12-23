import AppKit
import SwiftUI
import UserNotifications

@MainActor final class Monitor: ObservableObject {
    @Published var history: [String:[Sample]] = [:]
    @Published private(set) var codexBusy = false
    @Published private(set) var codexWarning: String?
    @Published private(set) var grokBusy = false
    @Published private(set) var grokWarning: String?
    @Published var current: String?
    @Published var busy = false
    enum SignInPhase { case idle, signingOut, browser, verifying }
    @Published private(set) var phase: SignInPhase = .idle
    @Published private(set) var switchMessage: String?
    @Published private(set) var offerRelogin = false
    private let browser: BrowserLogin?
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
    var activeBusy: Bool { group == .grok ? grokBusy : group == .codex ? codexBusy : group == .antigravity && busy }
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
                if self.interval > 0 && self.now >= self.codexNext && self.canReadCodex { self.refreshCodex() }
            }
        }
        if interval > 0 { refresh(); refreshCodex(); refreshGrok() }
    }
    func appeared() {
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
    func refreshCodex() {
        guard !preview, canReadCodex else { return }
        codexBusy = true
        codexAttempt = Date()
        codexNext = codexAttempt.addingTimeInterval(Double(interval*60))
        Task {
            defer { codexBusy = false; now = Date() }
            do {
                let result = try await Task.detached(priority:.utility) { try CodexProbe.read() }.value
                codexWarning = record(result) ? nil : Problem.storage.rawValue
            } catch {
                codexWarning = (error as? SubscriptionError ?? .unavailable).rawValue
            }
        }
    }
    func refreshGrok() {
        guard !preview, canReadGrok else { return }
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
    func refresh() {
        guard !preview, canRefresh else { return }
        busy = true
        switchMessage = nil
        Task {
            await collect(afterLogin:false)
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
                await collect(afterLogin:true)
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
            current = nil; history = [:]; warning = nil; codexWarning = nil; grokWarning = nil; lastVerified = nil; switchMessage = nil; offerRelogin = false; notice = "已清除本地额度记录"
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

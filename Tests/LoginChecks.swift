import Foundation
import AppKit
import SwiftUI

@main struct LoginChecks {
    static func check(_ value: Bool, _ label: String) {
        guard value else { print("FAIL",label); exit(1) }
        print("PASS \(label)")
    }
    @MainActor static func waitForIdle(_ model: Monitor) async throws {
        for _ in 0..<120 {
            if !model.busy { return }
            try await Task.sleep(for:.milliseconds(25))
        }
        fatalError("mock operation did not finish")
    }
    @MainActor static func capture(_ model: Monitor, _ name:String) throws {
        let hosting = NSHostingView(rootView:Panel(store:model))
        hosting.frame = NSRect(x:0,y:0,width:386,height:522)
        hosting.layoutSubtreeIfNeeded()
        let bitmap = hosting.bitmapImageRepForCachingDisplay(in:hosting.bounds)!
        hosting.cacheDisplay(in:hosting.bounds,to:bitmap)
        try bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/check-\(name).png"))
    }
    @MainActor static func main() async throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:tmp,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:tmp) }
        let exe = tmp.appendingPathComponent("fake-agy")
        let log = tmp.appendingPathComponent("operations")
        func actions() -> [String] {
            ((try? String(contentsOf:log,encoding:.utf8)) ?? "").split(separator:"\n").map(String.init)
        }
        func setup(_ body:String) throws {
            let script = """
            #!/bin/sh
            printf '%s\\n' "$*" >> "\(log.path)"
            \(body)
            """
            try script.write(to:exe,atomically:true,encoding:.utf8)
            try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:exe.path)
            try? FileManager.default.removeItem(at:log)
        }
        // Replace only the final system open call. No browser or real auth is used.
        let dir = tmp.appendingPathComponent("Orbit Quota.app/Contents/Resources/Safari")
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        let route = dir.appendingPathComponent("open")
        let captured = tmp.appendingPathComponent("destination")
        let code = try String(contentsOfFile:"Resources/Safari/open",encoding:.utf8)
        let expected = "exec /usr/bin/open -a /Applications/Safari.app \"$1\""
        check(code.contains(expected), "Safari is the explicit system open target")
        let captureCode = code.replacingOccurrences(of:"exec /usr/bin/open ",
            with:"printf '%s\\n' > \"\(captured.path)\" ")
        try captureCode.write(to:route,atomically:true,encoding:.utf8)
        try FileManager.default.setAttributes([.posixPermissions:0o755],ofItemAtPath:route.path)
        let base = ProcessInfo.processInfo.environment
        let target = "https://accounts.google.com/o/oauth2/v2/auth?redirect_uri=http%3A%2F%2Flocalhost&state=sample%2B123"
        try setup("""
        if [ "$1" = login ]; then
          [ "$BROWSER" = open ] && [ "$(command -v open)" = "\(route.path)" ] || exit 3
          open '\(target)'
        else
          [ "$(command -v open)" != "\(route.path)" ] || exit 4
        fi
        """)
        let isolated = BrowserLogin(executable:{exe},safariDirectory:dir)
        try await isolated.perform(.login)
        let result = try String(contentsOf:captured,encoding:.utf8)
        check(result == "-a\n/Applications/Safari.app\n" + target + "\n", "login routes unchanged URL to Safari, including when app path contains spaces")
        try await isolated.perform(.logout)
        check(ProcessInfo.processInfo.environment["PATH"] == base["PATH"] && ProcessInfo.processInfo.environment["BROWSER"] == base["BROWSER"], "logout and parent browser settings unchanged")
        try FileManager.default.removeItem(at:captured)
        for invalid in [["https://accounts.google.com.example.org/"],["http://accounts.google.com/"],["-a","Chrome"],[target,"more"]] {
            let process = Process()
            process.executableURL = route
            process.arguments = invalid
            try process.run()
            process.waitUntilExit()
            check(process.terminationStatus == 64 && !FileManager.default.fileExists(atPath:captured.path), "reject unrelated address or extra arguments")
        }
        let unavailable = BrowserLogin(executable:{exe},safariDirectory:tmp.appendingPathComponent("missing"))
        let initial = actions()
        do { try await unavailable.perform(.logout); fatalError("missing browser helper") }
        catch BrowserLogin.Failure.noSafari { check(actions()==initial, "missing helper blocks logout before launch") }
        let a = "first@example.org", b = "second@example.org"
        let mock = BrowserLogin(executable:{ exe }, limit:.seconds(2),safariDirectory:dir)
        let m = Monitor(preview:true,browser:mock) { _ in
            Sample(email:b,date:Date(),readings:[Reading(group:.antigravity,window:.short,remaining:0.45,reset:nil)])
        }
        var verified = [String]()
        m.loginIdentity = { b }
        m.onVerifiedLogin = { verified.append($0) }
        m.accounts = [a,b]; m.current = a
        try setup("exit 0")
        m.appeared(); m.refresh()
        m.switchAccount(signOutFirst:true)
        check(actions().isEmpty && !m.busy, "no implicit login or unconfirmed logout")
        m.switchAccount()
        m.switchAccount()
        check(m.phase == .browser && !m.canRefresh && m.current == nil, "exclusive switch and pending identity")
        try capture(m,"waiting")
        try await waitForIdle(m)
        check(verified == [b], "verified login dispatches once")
        check(actions()==["login"] && m.current==b && m.history[b]?.count==1 && m.history[a]==nil && !m.offerRelogin,"single login plus verified new sample")
        m.switchAccount()
        try await waitForIdle(m)
        check(actions()==["login","login"] && m.offerRelogin && m.switchMessage?.contains("原账号")==true,"same account never auto signs out")
        try capture(m,"unchanged")
        m.page = "confirm"
        try capture(m,"confirm")
        m.switchAccount(signOutFirst:true)
        try await waitForIdle(m)
        check(actions().suffix(2)==["logout","login"],"separate confirmation only")
        try setup("exit 1")
        m.switchAccount()
        try await waitForIdle(m)
        check(m.warning != nil && m.current == nil && actions()==["login"] && m.history[b]?.count==3,"failure preserves history without automatic logout")
        m.page = "confirm"
        m.switchAccount(signOutFirst:true)
        try await waitForIdle(m)
        check(actions()==["login","logout"],"failed logout does not continue")
        try setup("exec /bin/sleep 12")
        m.switchAccount()
        for _ in 0..<80 {
            if !actions().isEmpty { break }
            try await Task.sleep(for:.milliseconds(20))
        }
        check(actions()==["login"] && m.phase == .browser, "waiting on browser child before cancel")
        m.cancelLogin()
        try await waitForIdle(m)
        check(m.warning?.contains("停止等待")==true && actions()==["login"],"cancel releases manual login")
        let t = Monitor(preview:true,browser:BrowserLogin(executable:{exe},limit:.milliseconds(800),safariDirectory:dir)) { _ in fatalError() }
        t.accounts=[a,b]
        t.switchAccount()
        try await waitForIdle(t)
        check(t.warning?.contains("超时")==true && actions()==["login","login"],"timeout no retry")
        try setup("exit 0")
        let u = Monitor(preview:true,browser:mock) { _ in throw Problem.unknown }
        u.loginIdentity = { "other@example.org" }
        u.onVerifiedLogin = { verified.append($0) }
        u.accounts=[a,b]
        u.switchAccount()
        try await waitForIdle(u)
        check(verified == [b,b,b], "failed and cancelled logins never restart clients")
        let slow = Monitor(preview:true,browser:mock) { _ in throw Problem.usage }
        slow.accounts = [a,b]
        slow.loginIdentity = { b }
        slow.onVerifiedLogin = { verified.append($0) }
        slow.switchAccount()
        try await waitForIdle(slow)
        check(verified == [b,b,b,b] && slow.warning != nil,"login dispatch independent of quota failure")
        check(u.current == nil && u.history.isEmpty && u.warning == Problem.unknown.rawValue,"unlisted identity not saved")
    }
}

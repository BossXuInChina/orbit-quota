import SwiftUI
import Foundation
@main struct Checks {
    static let status = Data("Signed in as a@example.org (Google OAuth).\n".utf8)
    static let other = Data("Signed in as b@example.org (Google OAuth).\n".utf8)
    static let response = """
    {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[
    {"name":"Gemini Models","buckets":[{"id":"gemini-5h","window":"5h","remaining_fraction":1,"reset_time":"2032-01-04T01:02:03Z"},{"id":"gemini-weekly","window":"weekly","remaining_fraction":0.61544,"reset_time":"2032-01-06T01:02:03.456Z"}]},
    {"name":"Claude and GPT models","buckets":[{"id":"3p-weekly","window":"weekly","remaining_fraction":0},{"id":"3p-5h","window":"5h","remaining_fraction":0.029}]}
    ]}}}
    """
    static func check(_ condition: @autoclosure () throws -> Bool,_ label:String) throws {
        guard try condition() else { fatalError(label) }; print("PASS "+label)
    }
    @MainActor static func main() throws {
        if CommandLine.arguments.contains("--live") {
            let allowed = Array(CommandLine.arguments.dropFirst(2))
            let sample = try Probe.measure(allowed: allowed)
            print("Live sample:", sample.date, sample.readings.map { ($0.group.rawValue,$0.window.rawValue,$0.percent) })
            return
        }
        for opening in [true,false] {
            let path = (0...480).map { PanelMotion.travel(phase:CGFloat($0)/480,expanding:opening) }
            try check(path.first == 0 && path.last == 1 && zip(path,path.dropFirst()).allSatisfy { $0 <= $1 }, "monotone window path, expanding=\(opening)")
            let seconds=PanelMotion.duration(expanding:opening)
            let tick=1/(120*seconds)
            let first=PanelMotion.travel(phase:opening ? tick : 1-tick,expanding:opening)
            try check((opening ? first : 1-first)*764 >= 0.5, "resize begins within first 120 Hz tick")
            for usage in [true,false] {
                let rows=(0...3).map { slot in
                    (0...480).map { i in
                        PanelMotion.visibility(phase:CGFloat(i)/480,expanding:opening,usage:usage,slot:slot)
                    }
                }
                try check(rows.allSatisfy { row in
                    row.first == (usage ? 0 : 1) && row.last == (usage ? 1 : 0)
                        && zip(row,row.dropFirst()).allSatisfy { usage ? $0 <= $1 : $0 >= $1 }
                }, "each section reaches both endpoints without reversing")
                try check(zip(rows,rows.dropFirst()).allSatisfy { pair in
                    zip(pair.0,pair.1).allSatisfy { $0 + 0.00001 >= $1 }
                }, "top first on entry, bottom first on exit")
            }
        }
        try check(try Probe.identity(Data("Signed in as A@EXAMPLE.ORG (Google OAuth).".utf8)) == "a@example.org", "case normalization")
        do {
            _ = try Probe.identity(Data("Please sign in. abc@example.org".utf8))
            fatalError()
        } catch Problem.login { print("PASS ambiguous identity rejected") }
        let args = Query.allCases.map(\.args)
        try check(args == [["login","--status"],["usage","--json"]],"fixed read-only commands")
        var calls = [[String]]()
        let sample = try Probe.measure(allowed:["a@example.org"]) { q in
            calls.append(q.args)
            return q == .usage ? Data(response.utf8) : status
        }
        try check(calls == [args[0],args[1],args[0]],"identity checked on both sides")
        try check(sample.readings.count == 2 && sample.value(.antigravity,.long)?.percent == "61.5%" && sample.value(.legacy,.long) == nil,"Gemini buckets only")
        try check(sample.value(.antigravity,.long)?.reset != nil && sample.value(.antigravity,.short)?.reset != nil,"fractional and whole reset times")
        calls = []
        do {
            _ = try Probe.measure(allowed:["a@example.org","b@example.org"]) { q in
                calls.append(q.args)
                return q == .usage ? Data(response.utf8) : calls.count == 1 ? status : other
            }
            fatalError()
        } catch Problem.changed { print("PASS switched mid-query discarded") }
        calls = []
        do {
            _ = try Probe.measure(allowed:["c@example.org"]) { calls.append($0.args); return status }
            fatalError()
        } catch Problem.unknown { try check(calls.count == 1,"unlisted account skipped") }
        for bad in ["", "not json",response.replacingOccurrences(of:"0.61544",with:"1.9"),response.replacingOccurrences(of:"SUCCESS",with:"ERROR")] {
            do { _ = try Probe.parse(Data(bad.utf8)); fatalError() } catch Problem.format {}
        }
        print("PASS invalid and out of range rejected")
        let archive = try Archive(memory:true)
        try archive.add(sample)
        let s2 = Sample(email:"b@example.org",date:Date(),readings:sample.readings)
        try archive.add(s2)
        try check(try archive.history()["a@example.org"]?.first == sample,"separate SQLite histories")
        try archive.clear()
        try check(try archive.history().isEmpty,"clear history")
        let now = Date()
        let low = Reading(group:.antigravity,window:.short,remaining:0.045,reset:now.addingTimeInterval(300))
        try check(threshold(low,previous:nil,lastDate:nil,now:now) == 5,"single most urgent alert")
        try check(threshold(low,previous:low,lastDate:now,now:now) == nil,"no duplicate alert")
        try check(threshold(low,previous:nil,lastDate:nil,now:now.addingTimeInterval(400)) == nil,"no expired alert")
        try check(resets(now,at:now).contains("待确认"),"reset is unconfirmed")
        try check(resets(nil,at:now) == "未提供重置时间", "unknown reset has no countdown")
        for (seconds,label) in [(313200,"3天15小时后重置"),(86400,"1天0小时后重置"),
                                (86399,"23小时59分后重置"),(9780,"2小时43分后重置"),
                                (3600,"1小时0分后重置"),(3599,"59分钟后重置"),
                                (60,"1分钟后重置"),(1,"不到1分钟后重置")] {
            try check(resets(now.addingTimeInterval(Double(seconds)),at:now) == label, "countdown \(seconds)s")
        }
        for percent in [20,10,5] {
            let r = Reading(group:.antigravity,window:.long,remaining:Double(percent)/100,reset:nil)
            try check(threshold(r,previous:nil,lastDate:nil,now:now) == percent, "alert at " + String(percent))
        }
        let identity = try CodexProbe.Identity(["account":["type":"chatgpt","planType":"pro","email":"demo@example.org"]])
        let secondary = try CodexProbe.Identity(["account":["type":"chatgpt","planType":"pro","email":"else@example.org"]])
        let weekly:[String:Any] = ["usedPercent":11,"windowDurationMins":10080,"resetsAt":Int(now.timeIntervalSince1970)+200000]
        let short:[String:Any] = ["usedPercent":100,"windowDurationMins":300,"resetsAt":Int(now.timeIntervalSince1970)+4000]
        let limits:[String:Any] = ["rateLimitsByLimitId":["codex":["primary":weekly,"secondary":NSNull()]],"rateLimitResetCredits":["availableCount":1]]
        let codex = try CodexProbe.parse(limits,before:identity,after:identity,date:now)
        try check(codex.value(.codex,.long)?.percent == "89%" && codex.value(.codex,.short) == nil && codex.resetCount == 1,"Codex weekly primary, no inferred 5h")
        let plusID = try CodexProbe.Identity(["account":["type":"chatgpt","planType":"plus","email":"plus@example.org"]])
        let plus = try CodexProbe.parse(["rateLimits":["primary":short,"secondary":weekly]],before:plusID,after:plusID,date:now.addingTimeInterval(5),plus:true)
        try check(plus.displayAccount == "plus@example.org" && plus.email != codex.email,"separate Plus history")
        do { _ = try CodexProbe.parse(limits,before:identity,after:identity,date:now,plus:true); fatalError() }
        catch SubscriptionError.wrongPlan { print("PASS wrong Plus login rejected") }
        let both = try CodexProbe.parse(["rateLimits":["primary":short,"secondary":weekly]],before:identity,after:identity,date:now)
        try check(both.value(.codex,.short)?.percent == "0%" && both.value(.codex,.long)?.percent == "89%","Codex duration mapping and empty quota")
        do { _ = try CodexProbe.parse(limits,before:identity,after:secondary,date:now); fatalError() }
        catch SubscriptionError.changed { print("PASS Codex changed identity") }
        do { _ = try CodexProbe.Identity(["account":["type":"apiKey"]]); fatalError() }
        catch SubscriptionError.signIn { print("PASS no API login") }
        do { _ = try CodexProbe.parse(["rateLimits":["primary":["usedPercent":101,"windowDurationMins":300]]],before:identity,after:identity,date:now); fatalError() }
        catch SubscriptionError.format { print("PASS invalid Codex percent") }
        do { _ = try CodexProbe.parse(["rateLimits":["limitId":"other","primary":weekly]],before:identity,after:identity,date:now); fatalError() }
        catch SubscriptionError.format { print("PASS unrelated quota rejected") }
        let retired = try JSONDecoder().decode(Sample.self,from:Data(#"{"email":"grok:manual","date":1,"botReport":true,"readings":[{"group":"Grok Bot","window":"weekly","remaining":0.99}]}"#.utf8))
        try check(Group.allCases == [.antigravity,.codex,.grok],"visible tabs")
        try check(try JSONDecoder().decode(Group.self,from:Data(#""Gemini""#.utf8)) == .antigravity && Group.antigravity.rawValue == "Gemini","old Google snapshots and preference key retained")
        try check(Group.allCases.map(\.productName) == ["Antigravity","ChatGPT","Grok Bot"],"product names independent of quota bucket identifiers")
        let legacy = Sample(email:"demo@example.org",date:now,readings:[Reading(group:.legacy,window:.long,remaining:0.4,reset:nil)])
        for item in [legacy,codex,retired] { try archive.add(item) }
        try check(try archive.history().count == 3,"separate histories and legacy decoding")
        let identityGrok = Data(#"{"isAuthenticated":true,"status":"authenticated","userInfo":{"userId":54,"email":"Demo@example.org"}}"#.utf8)
        let otherGrok = Data(#"{"isAuthenticated":true,"status":"authenticated","userInfo":{"userId":55,"email":"Demo@example.org"}}"#.utf8)
        let resetGrok = ISO8601DateFormatter().string(from:Date().addingTimeInterval(7200))
        func limitsGrok(_ period:String = "weekly", _ used:Double = 9.49079, _ partial:String = "null", _ time:String? = nil) -> Data {
            Data("""
            {"status":"ok","plan":"Premium","period":"\(period)","usedPercent":\(used),"resetsAt":"\(time ?? resetGrok)","payAsYouGo":{"usedCents":900},"partialFailure":\(partial)}
            """.utf8)
        }
        var grokCalls:[[String]] = []
        let liveGrok = try GrokProbe.measure { q in
            grokCalls.append(q.args)
            return q == .identity ? identityGrok : limitsGrok()
        }
        try check(grokCalls == [["whoami","--format","json"],["usage","--json"],["whoami","--format","json"]],"Grok plan-only query with surrounding identity checks")
        try check(liveGrok.email == "grok-cli:demo@example.org" && liveGrok.plan == "Premium" && liveGrok.value(.grok,.long)?.percent == "90.5%" && liveGrok.readings.count == 1,"Grok weekly remaining ignores paid usage")
        try archive.add(liveGrok)
        try check(try archive.history().count == 4 && archive.history()[liveGrok.email]?.first == liveGrok,"Grok CLI history is separate from legacy snapshots")
        for data in [limitsGrok("monthly"), limitsGrok("weekly",101), limitsGrok("weekly",-1), limitsGrok("weekly",9,"true"), limitsGrok("weekly",9,"null","2000-01-01T00:00:00Z"),Data("{}".utf8)] {
            do { _ = try GrokProbe.measure { $0 == .identity ? identityGrok : data }; fatalError("invalid Grok data accepted") }
            catch Problem.format { print("PASS reject unexpected Grok limit") }
        }
        var numCalls = 0
        do {
            _ = try GrokProbe.measure { q in
                numCalls += 1
                return q == .usage ? limitsGrok() : numCalls == 1 ? identityGrok : otherGrok
            }
            fatalError("account changed during Grok query")
        } catch Problem.changed { print("PASS account changed during Grok query") }
        var stopped = false
        do {
            _ = try GrokProbe.measure { q in
                if q == .usage { fatalError("usage without Grok login") }
                return Data(#"{"status":"unauthenticated","isAuthenticated":false}"#.utf8)
            }
        } catch Problem.login { stopped = true }
        try check(stopped,"no login or usage on unauthenticated account")
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        for motion in [OrbitRotation(steps:[1,3,2,2,1,3,2,1]), OrbitRotation()] {
            var units = 0
            for step in motion.steps + motion.steps {
                precondition((1...3).contains(step))
                units += step
                precondition(abs(motion.degrees(at:Double(units)/3) - Double(units)*120) < 0.00001)
            }
            var prior = motion.degrees(at:0)
            var lastSpeed: Double?
            for frame in 1...(units*40) {
                let current = motion.degrees(at:Double(frame)/120)
                let speed = (current - prior) * 120
                precondition(speed > 0 && speed < 500)
                if let lastSpeed { precondition(abs(speed - lastSpeed) < 25) }
                lastSpeed = speed
                prior = current
            }
        }
        print("PASS clockwise 120/240/360 degree beats with continuous speed")
        // Compare against the source SVG directly, independently of the loader's image cache.
        let original = NSImage(contentsOfFile:"Resources/Orbit.svg")!
        func pixels<V: View>(_ view: V) -> Data {
            let renderer = ImageRenderer(content:view.frame(width:132,height:132).background(Color.white))
            renderer.scale = 2
            return renderer.cgImage!.dataProvider!.data! as Data
        }
        let reference = Image(nsImage:original).renderingMode(.original)
            .resizable().interpolation(.high)
        try check(pixels(OrbitLoader(degrees:0,stationary:true)) == pixels(reference),"reduced motion retains exact SVG")
        let start = pixels(OrbitLoader(degrees:0))
        try check(start == pixels(OrbitLoader(degrees:360)), "continuous animated silhouette at wrap")
        let profiles = (0...3600).map { OrbitLoader.profile(at:Double($0)/10) }
        for (a,b) in zip(profiles,profiles.dropFirst()) {
            precondition(a.waist > 5 && a.waist < 10.7 && abs(a.waist-b.waist) < 0.02)
            precondition(abs(a.span-b.span) < 0.12)
        }
        print("PASS continuous concave waist and rim")
        for (lo,hi) in OrbitLoader.arcs {
            let center = (lo + hi)/2
            try check(abs(OrbitLoader.profile(at:center).span - (hi-lo)/2) < 0.001, "profile tracks sector at \(center)°")
        }
        let centers = OrbitLoader.arcs.map { ($0.0+$0.1)/2 }
        let gaps = [-82.0,-12,56,118,173,229]
        let innerGaps: [(Double, Double)] = [
            (-82.0,36.0), (-5.0,24.0), (-8.5,32.0), (56.0,26.0), (56.0,33.0),
            (118.0,29.0), (118.0,35.0), (175.0,33.0), (229.5,36.0)
        ]
        var stationaryBand = [Int:CGFloat]()
        var stationaryInner = [Int:CGFloat]()
        for angle in Array(stride(from:5.0,to:360.0,by:5.0)) + centers + gaps.map({ $0+405 }) {
            let renderer = ImageRenderer(content:OrbitLoader(degrees:angle).frame(width:200,height:200).background(Color.white))
            let bitmap = NSBitmapImageRep(cgImage:renderer.cgImage!)
            func ink(_ degrees: Double, _ radius: Double) -> Bool {
                let t = degrees * .pi / 180
                let x = Int(100 + radius * cos(t)), y = Int(100 + radius * sin(t))
                return bitmap.colorAt(x:x,y:y)!.usingColorSpace(.deviceRGB)!.redComponent < 0.5
            }
            let hand = angle - 45
            let theta = hand * .pi / 180
            for y in 0..<200 {
                for x in 0..<200 {
                    let dx = Double(x)-99.5, dy = Double(y)-99.5
                    let radius = hypot(dx,dy)
                    guard radius >= 34 && radius <= 92 else { continue }
                    let pixel = bitmap.colorAt(x:x,y:y)!.usingColorSpace(.deviceRGB)!.redComponent
                    if radius > 91 { precondition(pixel > 0.5, "outside rim") }
                    let dot = dx*cos(theta)+dy*sin(theta)
                    let index = y*200+x
                    if radius >= 78 {
                        // Only the foreground hand may cover a stationary slot.
                        if dot > radius*cos(20 * Double.pi/180) { continue }
                        if let original = stationaryBand[index] { precondition(abs(original - pixel) < 1.0/255,"outer track moved \(x),\(y) at \(hand) original \(original) vs \(pixel)") }
                        else { stationaryBand[index] = pixel }
                    } else {
                        // Uncovered inner petals must remain fixed without ring-to-ring adhesion or wobble.
                        if dot > radius*cos(40 * Double.pi/180) { continue }
                        if let original = stationaryInner[index] { precondition(abs(original - pixel) < 1.0/255,"inner track moved \(x),\(y) at \(hand) original \(original) vs \(pixel)") }
                        else { stationaryInner[index] = pixel }
                    }
                }
            }
            for r in 0...89 { precondition(ink(hand,Double(r)), "pointer disconnected at \(hand)° r=\(r)") }
            for gap in gaps where cos((gap-hand) * .pi/180) < cos(20 * Double.pi/180) {
                precondition(!ink(gap,81), "stationary gap moved")
            }
            for (gap, rSvg) in innerGaps where cos((gap-hand) * .pi/180) < cos(22 * Double.pi/180) {
                precondition(!ink(gap, rSvg * 2), "inner gap bridged at \(gap)° r=\(rSvg) hand=\(hand)°")
            }
        }
        // Verify large-scale rendering keeps all uncovered inner and outer gaps strictly separate.
        for center in centers {
            let renderer = ImageRenderer(content:OrbitLoader(degrees:center + 360).frame(width:300,height:300).background(Color.white))
            let bitmap = NSBitmapImageRep(cgImage:renderer.cgImage!)
            let hand = center - 45
            for (gap, rSvg) in innerGaps + gaps.map({ ($0, 40.5) }) where cos((gap-hand) * .pi/180) < cos(22 * Double.pi/180) {
                let rad = gap * .pi / 180
                let x = Int(150 + rSvg * 3 * cos(rad)), y = Int(150 + rSvg * 3 * sin(rad))
                let red = bitmap.colorAt(x:x,y:y)!.usingColorSpace(.deviceRGB)!.redComponent
                precondition(red > 0.5, "300pt gap bridged at \(gap)° r=\(rSvg) center=\(center)°")
            }
        }
        print("PASS full-length rotating hand across all six slots and fixed uncovered rim")
        let store = Monitor(preview:true)
        let names = ["alice@example.org","bravo@example.org","charlie@example.org"]
        store.accounts = names
        store.current = names[0]
        for (index,email) in names.prefix(2).enumerated() {
            let a = Reading(group:.antigravity,window:.short,remaining:index == 0 ? 1 : 0.8,reset:now.addingTimeInterval(index == 0 ? 17632 : -50))
            let b = Reading(group:.antigravity,window:.long,remaining:index == 0 ? 0.61544 : 0.18,reset:now.addingTimeInterval(150021))
            store.history[email] = (0..<5).map { n in
                Sample(email: email,date: now.addingTimeInterval(-Double(index*3600+n*86400)),readings:[a,b,low])
            }
        }
        try check(store.strip.columns.first?.short == "100%", "menu percentage")
        store.now = now.addingTimeInterval(20000)
        try check(store.strip.columns.first?.short == "—","stale bar never refilled")
        store.now = now
        store.history[codex.email]=[codex]
        store.history[retired.email] = [retired]
        try check(store.grokKey == nil && store.strip.columns.last?.week == "—","legacy report never supplies current Grok usage")
        store.history[liveGrok.email] = [liveGrok]
        try check(store.strip.columns.last?.week == "90.5%" && store.strip.columns.last?.short == "—","Grok CLI only, no 5-hour estimate")
        store.now = now.addingTimeInterval(8000)
        try check(store.strip.columns.last?.week == "—","expired CLI weekly usage hidden")
        store.now = now
        try check(store.menuDescription.contains("Antigravity") && !store.menuDescription.contains("Gemini"),"Antigravity menu tooltip and accessibility name")
        let initial = store.strip
        try check(initial.columns.map(\.twoRows) == [true,false,false], "weekly-only products use centered single rows")
        try check(MenuStrip.Column(group:.codex,short:"0%",week:"90%").twoRows,"real zero is a valid short quota")
        try check(initial.width == MenuStrip.stride * 2 + 56, "no legend or separator slots")
        for tab in Group.allCases {
            store.group = tab
            try check(initial == store.strip && initial.image().isTemplate,"all-products strip independent of tab")
        }
        store.current = names[1]; store.busy = true
        try check(store.ordered == names && store.strip.length == initial.length,"stable account slots and bar width while refreshing")
        store.current = nil; store.busy = false
        try check(store.ordered == names && store.strip.length == initial.length,"stable layout after missing account")
        store.current = names[0]; store.group = .antigravity
        store.bar = 2
        let smallWidth = store.strip.length
        store.group = .codex
        try check(smallWidth == store.strip.length && smallWidth < initial.length,"fixed single-product mode")
        store.bar = 0
        try check(store.strip.columns.isEmpty && store.strip.image().isTemplate,"neutral icon-only mode")
        let symbol = store.strip.image()
        try check(symbol.size == NSSize(width:18,height:18) && store.strip.length == 28, "menu symbol preserves the 18pt slot")
        for scale in [1,2] {
            let side = 18 * scale
            let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil, pixelsWide:side, pixelsHigh:side,
                bitsPerSample:8, samplesPerPixel:4, hasAlpha:true, isPlanar:false, colorSpaceName:.deviceRGB,
                bytesPerRow:0, bitsPerPixel:0)!
            NSGraphicsContext.saveGraphicsState()
            let context = NSGraphicsContext(bitmapImageRep:bitmap)!
            NSGraphicsContext.current = context
            context.cgContext.scaleBy(x:CGFloat(scale), y:CGFloat(scale))
            symbol.draw(at:.zero, from:.zero, operation:.copy, fraction:1)
            NSGraphicsContext.restoreGraphicsState()
            var solid = 0, clear = 0
            for y in 0..<side {
                for x in 0..<side {
                    let alpha = bitmap.colorAt(x:x, y:y)!.alphaComponent
                    if alpha > 0.8 { solid += 1 }
                    if alpha < 0.1 { clear += 1 }
                }
            }
            try check(solid > side*side/8 && clear > side*side/5, "menu symbol has solid ink and visible negative space at \(scale)x")
        }
        store.bar = 1; store.group = .antigravity
        let worst = MenuStrip(columns:Group.allCases.map { .init(group:$0,short:">99.9%",week:"<0.1%") })
        let demo = NSImage(size:.init(width:225,height:93))
        demo.lockFocus()
        NSColor.white.setFill()
        NSRect(x:0,y:0,width:225,height:93).fill()
        for (i,strip) in [initial,worst].enumerated() {
            let img = strip.image()
            img.draw(at:.init(x:10,y:CGFloat(63-30*i)),from:.zero,operation:.sourceOver,fraction:1)
        }
        NSColor.black.setFill()
        NSRect(x:0,y:0,width:225,height:30).fill()
        let mask = initial.image()
        let tint = NSImage(size:mask.size)
        tint.lockFocus()
        mask.draw(at:.zero,from:.zero,operation:.copy,fraction:1)
        NSColor.white.setFill()
        NSRect(origin:.zero,size:mask.size).fill(using:.sourceAtop)
        tint.unlockFocus()
        tint.draw(at:NSPoint(x:10,y:4),from:.zero,operation:.sourceOver,fraction:1)
        demo.unlockFocus()
        try NSBitmapImageRep(data:demo.tiffRepresentation!)!.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/check-strip.png"))
        store.linked = [names[1]]
        store.t3Email = names[1]
        try check(store.menuSample(.antigravity)?.email == names[1], "menu tracks independent T3 account")
        store.failedProfiles = [names[1]]
        try check(store.menuSample(.antigravity) == nil,"failed refresh cannot present stale T3 quota")
        store.failedProfiles = []
        store.t3Email = names[0]
        for (index,page) in ["home","prefs",names[0],"home","home","home","home","home","home",codex.email,liveGrok.email,"home","home","home","home"].enumerated() {
            if index == 6 { store.group = .codex; try check(store.strip.columns[1].week == "89%" && store.strip.columns[1].short == "—","no 5h substitution") }
            if index == 7 {
                store.group = .grok
                try check(store.selectedSample == liveGrok && store.menuDescription.contains("Grok Build CLI") && store.strip.length == initial.length,"CLI source and fixed bar width")
            }
            if index == 8 { store.history[liveGrok.email] = nil }
            if index == 9 { store.group = .codex }
            if index == 10 { store.group = .grok; store.history[liveGrok.email] = [liveGrok] }
            if index == 11 { store.group = .codex; store.history[codex.email] = [both] }
            if index == 12 { store.group = .grok }
            if index >= 13 {
                store.group = .codex
                store.history[plus.email] = [plus]
                try check(store.plusSample == plus && store.selectedSample == both,"Plus cannot replace primary in menu")
            }
            store.page = page
            if index == 4 { store.warning = Problem.timeout.rawValue; store.current = nil; store.group = .antigravity }
            if index == 5 {
                store.accounts = [String(repeating:"long",count:12) + "@example.org",names[1],names[2]]
                store.current = store.accounts.first
                store.warning = nil
                store.group = .antigravity
            }
            let view = Panel(store:store, snapshot:true).background { OrbitBackdrop() }.environment(\.colorScheme,[3,8,11,12,14].contains(index) ? .dark : .light)
            let hosting = NSHostingView(rootView:view)
            hosting.frame = NSRect(x:0,y:0,width:386,height:522)
            hosting.layoutSubtreeIfNeeded()
            let bitmap = hosting.bitmapImageRepForCachingDisplay(in:hosting.bounds)!
            hosting.cacheDisplay(in:hosting.bounds,to:bitmap)
            try bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/check-\(index).png"))
            if [0,2,3].contains(index) {
                store.busy = true
                let active = NSHostingView(rootView:Panel(store:store,snapshot:true).background { OrbitBackdrop() }
                    .environment(\.colorScheme,index == 3 ? .dark : .light))
                active.frame = hosting.frame
                active.layoutSubtreeIfNeeded()
                let frame = active.bitmapImageRepForCachingDisplay(in:active.bounds)!
                active.cacheDisplay(in:active.bounds,to:frame)
                try frame.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/refresh-\(index).png"))
                try check(frame.pixelsWide == bitmap.pixelsWide && frame.pixelsHigh == bitmap.pixelsHigh,"refresh maintains popover size \(index)")
                store.busy = false
            }
        }
        print("PASS fifteen offscreen views")
        // Compare actual rendered divider/tab positions across different page heights.
        func alignment(_ i:Int) throws -> [Int] {
            let b = NSBitmapImageRep(data:try Data(contentsOf:URL(fileURLWithPath:"build/check-\(i).png")))!
            let k = b.pixelsWide/386
            return (60*k..<110*k).filter { y in
                // Scan the whole row so rounded ends, glyphs and the title logo cannot bias the test.
                (0..<b.pixelsWide).contains { x in
                    let c = b.colorAt(x:x,y:y)!.usingColorSpace(.deviceRGB)!
                    return c.blueComponent - c.redComponent > 0.3
                }
            }
        }
        let base = try alignment(0)
        try check(!base.isEmpty && base == (try alignment(6)) && base == (try alignment(7)) && base == (try alignment(8)), "tab positions identical across services")
    }
}

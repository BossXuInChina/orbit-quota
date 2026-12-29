import SwiftUI
import SQLite3


actor UsageCollector {
    static let shared = UsageCollector()
    private var last = Date.distantPast
    private var healthy = true
    func scan(force:Bool=false) -> Bool {
        if !force && Date().timeIntervalSince(last)<10 { return healthy }
        guard let url = Bundle.main.url(forResource:"collect_usage",withExtension:"py") else { return false }
        let child = Process()
        child.executableURL = URL(fileURLWithPath:"/usr/bin/python3")
        child.arguments = ["-IB",url.path]
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        child.standardInput = FileHandle.nullDevice
        do {
            try child.run()
            child.waitUntilExit()
            healthy = child.terminationStatus==0
        } catch { healthy=false }
        last=Date()
        return healthy
    }
}

extension Notification.Name { static let orbitReload = Notification.Name("orbitReloadUsage") }

struct UsageTotals {
    var count = 0, fresh = 0, output = 0, hit = 0, written = 0
    var cost = 0.0
    var tokens:Int { fresh + output + hit + written }
    var rate:Double { Double(hit) / Double(max(1,fresh+hit+written)) }
    mutating func add(_ v:Self) {
        count += v.count; fresh += v.fresh; output += v.output
        hit += v.hit; written += v.written; cost += v.cost
    }
    func value(_ metric:Int) -> Double { [cost,Double(count),Double(tokens),rate*100][metric] }
}
struct UsageRow: Identifiable {
    let id:Int, date:Date, app:String, provider:String, model:String, effort:String
    let status:Int, first:Int, duration:Int, data:UsageTotals, priced:Bool
    var speed:String {
        let dt = duration-first
        guard first>0,dt>=1000,data.output>=100 else { return "—" }
        return String(format:"≈%.0f",Double(data.output)*1000/Double(dt))
    }
}
struct UsageFilter: Equatable {
    var days=1, app="", model="", provider="", status=0
    var slot:Int?
}
struct UsageSnapshot {
    var rows:[UsageRow]=[], apps:[String]=[], models:[String]=[], providers:[String]=[]
    var sums=UsageTotals(), bars=[UsageTotals](), labels=[String]()
    var byModel=[String:UsageTotals](), byProvider=[String:UsageTotals]()
    var latest:Date?, readAt:Date?
    var unpriced=0
    static func latestStamp() -> Date? {
        let url=FileManager.default.homeDirectoryForCurrentUser.appending(path:"Library/Application Support/OrbitQuotaTrial/usage.sqlite")
        var db:OpaquePointer?, statement:OpaquePointer?
        defer {sqlite3_finalize(statement);sqlite3_close(db)}
        guard sqlite3_open_v2(url.path,&db,SQLITE_OPEN_READONLY,nil)==SQLITE_OK,
              sqlite3_prepare_v2(db,"SELECT max(created_at) FROM proxy_request_logs",-1,&statement,nil)==SQLITE_OK,
              sqlite3_step(statement)==SQLITE_ROW else {return nil}
        return Date(timeIntervalSince1970:sqlite3_column_double(statement,0))
    }
    static func dayLabel(_ date:Date)->String {
        let d=Calendar.current.dateComponents([.month,.day],from:date)
        return String(format:"%02d/%02d",d.month!,d.day!)
    }
    static func read(_ f:UsageFilter, now:Date=Date(), database:URL=FileManager.default.homeDirectoryForCurrentUser.appending(path:"Library/Application Support/OrbitQuotaTrial/usage.sqlite")) throws -> Self {
        var db:OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(database.path,&db,SQLITE_OPEN_READONLY,nil)==SQLITE_OK else { throw CocoaError(.fileReadNoSuchFile) }
        sqlite3_busy_timeout(db,1800)
        let cal=Calendar.current
        let today=cal.startOfDay(for:now)
        let start=cal.date(byAdding:.day,value:1-f.days,to:today)!
        var result=Self()
        let hourly=f.days==1
        let n=hourly ? cal.component(.hour,from:now)+1 : f.days
        result.bars=Array(repeating:UsageTotals(),count:n)
        result.labels=(0..<n).map { hourly ? String(format:"%02d:00",$0) : Self.dayLabel(cal.date(byAdding:.day,value:$0,to:start)!) }
        let sql="""
        SELECT created_at,app_type,provider_id,model,reasoning_effort,status_code,first_token_ms,
        latency_ms,input_tokens,output_tokens,cache_read_tokens,cache_creation_tokens,
        total_cost_usd,input_token_semantics,pricing_tier
        FROM proxy_request_logs WHERE created_at BETWEEN ? AND ? ORDER BY created_at DESC,rowid DESC
        """
        var stmt:OpaquePointer?
        guard sqlite3_prepare_v2(db,sql,-1,&stmt,nil)==SQLITE_OK else { throw CocoaError(.fileReadCorruptFile) }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt,1,Int64(start.timeIntervalSince1970))
        sqlite3_bind_int64(stmt,2,Int64(now.timeIntervalSince1970))
        func num(_ i:Int32)->Int { Int(sqlite3_column_int64(stmt,i)) }
        func str(_ i:Int32)->String { sqlite3_column_text(stmt,i).map{String(cString:$0)} ?? "" }
        var apps=Set<String>(), models=Set<String>(), providers=Set<String>()
        var dayIndex=[Int:Int]()
        var id=0
        while true {
            let code=sqlite3_step(stmt)
            if code==SQLITE_DONE { break }
            guard code==SQLITE_ROW else { throw CocoaError(.fileReadUnknown) }
            let epoch=num(0), date=Date(timeIntervalSince1970:Double(epoch))
            if result.latest==nil { result.latest=date }
            let raw=str(1)
            let app=raw=="agy" ? "Antigravity" : raw=="codex" ? "Codex" : raw.capitalized
            let provider=str(2).hasSuffix("_session") ? app+" · 会话日志" : str(2)
            let model=str(3)
            apps.insert(app)
            if f.app.isEmpty || f.app==app {
                providers.insert(provider)
                if f.provider.isEmpty || f.provider==provider { models.insert(model) }
            }
            guard (f.app.isEmpty || f.app==app), (f.provider.isEmpty || f.provider==provider),
                  (f.model.isEmpty || f.model==model) else { continue }
            let status=num(5)
            guard f.status==0 || f.status==(status==0 ? 3 : (200..<300).contains(status) ? 1 : 2) else { continue }
            let slot:Int
            if let cached=dayIndex[epoch/3600] { slot=cached }
            else {
                slot=hourly ? cal.component(.hour,from:date) : cal.dateComponents([.day],from:start,to:cal.startOfDay(for:date)).day!
                dayIndex[epoch/3600]=slot
            }
            guard result.bars.indices.contains(slot) else { continue }
            // Codex includes cached input in its input count. ACP reports fresh input separately.
            let fresh=max(0,num(8)-(num(13)==1 ? num(10):0))
            let v=UsageTotals(count:1,fresh:fresh,output:num(9),hit:num(10),written:num(11),cost:sqlite3_column_double(stmt,12))
            result.bars[slot].add(v)
            guard f.slot==nil || f.slot==slot else { continue }
            if sqlite3_column_type(stmt,12)==SQLITE_NULL { result.unpriced+=1 }
            result.sums.add(v)
            result.byModel[model,default:UsageTotals()].add(v)
            result.byProvider[provider,default:UsageTotals()].add(v)
            id+=1
            let effort=(str(4).isEmpty ? "—" : str(4))+(str(14)=="fast" ? " ⚡︎":"")
            result.rows.append(UsageRow(id:id,date:date,app:app,provider:provider,model:model,effort:effort,status:status,first:num(6),duration:num(7),data:v,priced:sqlite3_column_type(stmt,12) != SQLITE_NULL))
        }
        result.apps=apps.sorted(); result.models=models.sorted(); result.providers=providers.sorted()
        result.readAt=now
        return result
    }
}

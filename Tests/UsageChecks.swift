import Foundation
import SQLite3

@main struct UsageChecks {
    static func main() throws {
        let path=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:path) }
        var db:OpaquePointer?
        precondition(sqlite3_open(path.path,&db)==SQLITE_OK)
        let now=Calendar.current.date(bySettingHour:12,minute:30,second:0,of:Date())!
        let t=Int(now.timeIntervalSince1970)
        let sql="""
        CREATE TABLE proxy_request_logs(created_at,app_type,provider_id,model,reasoning_effort,status_code,first_token_ms,latency_ms,input_tokens,output_tokens,cache_read_tokens,cache_creation_tokens,total_cost_usd,input_token_semantics,pricing_tier);
        INSERT INTO proxy_request_logs VALUES
        (\(t),'codex','_codex_session','a','medium',200,2615,9829,71020,556,69801,0,'0.1198248',1,'fast'),
        (\(t-3600),'agy','_agy_session','b','xhigh',200,6813,15034,8124,1430,282929,0,'0.08826135',2,NULL),
        (\(t-86400),'agy','_agy_session','b','xhigh',500,NULL,200,50,0,0,0,'0',2,NULL);
        """
        precondition(sqlite3_exec(db,sql,nil,nil,nil)==SQLITE_OK)
        sqlite3_close(db)
        func read(_ f:UsageFilter) throws -> UsageSnapshot { try UsageSnapshot.read(f,now:now,database:path) }
        let all=try read(UsageFilter())
        precondition(all.sums.count==2 && all.sums.tokens==364059 && all.sums.fresh==9343)
        precondition(abs(all.sums.cost-0.20808615)<0.000001)
        precondition(all.byProvider.count==2 && all.byModel.count==2)
        let hour=try read(UsageFilter(slot:11))
        precondition(hour.rows.first?.app=="Antigravity" && hour.rows.count==1 && hour.bars[12].count==1)
        let week=try read(UsageFilter(days:7,app:"Antigravity",model:"b",status:2))
        precondition(week.rows.count==1 && week.rows.first?.status==500)
        print("PASS usage totals, cached input semantics, source, date, model, status and hour filters")
    }
}

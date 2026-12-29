"""Incremental, local-only usage index. Never persist message bodies or source paths."""
import datetime, fcntl, hashlib, json, os, re, sqlite3, subprocess, time
from pathlib import Path

HOME=Path.home()
ROOT=HOME/'Library/Application Support/OrbitQuotaTrial'
DB=ROOT/'usage.sqlite'
ZSTD=next((p for p in (HOME/'.homebrew/bin/zstd', Path('/opt/homebrew/bin/zstd'), Path('/usr/local/bin/zstd')) if p.is_file()),None)

def sources():
    for folder in [HOME/'.codex/sessions',HOME/'.codex-plus/sessions',HOME/'.codex/archived_sessions']:
        if folder.is_symlink(): continue
        for p in folder.glob('**/rollout-*.jsonl'): yield 'codex',p
    for folder,pattern in [(HOME/'.gemini','*/brain'),(HOME/'.t3/userdata/providers/antigravity','*/antigravity-acp/brain'),(ROOT,'agy-*/.gemini/*/brain')]:
        for p in folder.glob(pattern+'/*/.system_generated/logs/transcript_full.jsonl'): yield 'agy',p
    for p in (HOME/'.workbuddy/projects').glob('**/*.jsonl'): yield 'workbuddy',p
    for p in (HOME/'.dsh/sessions').glob('**/session*.jsonl.zstd'): yield 'dsh',p

def stamp(v):
    if isinstance(v,(int,float)): return int(v if v>1e11 else v*1000)
    return int(datetime.datetime.fromisoformat(v.replace('Z','+00:00')).timestamp()*1000)

def usage(app,line,s):
    if app=='codex':
        if not any(k in line[:190] for k in (b'"turn_context"',b'"event_msg"',b'"response_item"',b'"compacted"')): return
        if b'"response_item"' in line[:120] and b'"role":"assistant"' not in line[:350] and b'"type":"reasoning"' not in line[:250]: return
        x=json.loads(line); p=x.get('payload') or {}
        if x['type']=='compacted':
            # Only the compaction's own usage, never an inherited previous response.
            rec=p.get('latest_token_usage_record') or {}
            rid=p.get('compaction_response_id')
            v=rec.get('usage')
            if not rid or rid!=rec.get('response_id') or not v:return
            return ('compact:'+rid,stamp(x['timestamp']),rec.get('model'),s.get('effort'),
                    v['input_tokens'],v['output_tokens'],v.get('cached_input_tokens'),
                    v.get('cache_write_input_tokens'),0,0,s.get('tier'))
        kind=p.get('type')
        if kind=='thread_settings_applied':
            settings=p.get('thread_settings') or {}
            s['tier']='fast' if settings.get('service_tier') in ('priority','fast') else None
            return
        if x['type']=='turn_context':
            s.update(model=p.get('model'),effort=p.get('effort'),tier=s.get('tier'))
            return
        if kind in ('task_started','user_message'):
            s.update(start=stamp(x['timestamp']),first=0)
        if kind in ('agent_message','reasoning') or (p.get('role')=='assistant' and kind=='message'):
            if not s.get('first'): s['first']=stamp(x['timestamp'])
        if kind!='token_count' or not p.get('info'): return
        info=p['info']; v=info.get('last_token_usage')
        if not v: return
        total=(info.get('total_token_usage') or {}).get('total_tokens')
        ts=stamp(x['timestamp'])
        key=total if total else ts
        if key==s.get('last'): return
        s['last']=key
        start=s.get('start',ts); first=s.get('first',0)
        s.update(start=ts,first=0)
        return (str(key),ts,s.get('model'),s.get('effort'),v['input_tokens'],v['output_tokens'],v.get('cached_input_tokens'),v.get('cache_write_input_tokens'),max(0,ts-start),max(0,first-start),s.get('tier'))
    if app=='agy':
        if b'"input_tokens"' not in line:return
        x=json.loads(line)
        if not x.get('model') or 'step_index' not in x:return
        model=x['model']
        effort=model.rsplit('-',1)[-1]
        return (str(x['step_index']),stamp(x['created_at']),model,effort if effort in ('low','medium','high','xhigh','max') else None,x.get('input_tokens'),x.get('output_tokens'),x.get('cache_read_tokens'),x.get('cache_creation_tokens'),0,0,None)
    if app=='workbuddy':
        if b'"usage"' not in line:return
        x=json.loads(line); p=x.get('providerData') or {}; v=(x.get('message') or {}).get('usage')
        if not v or not p.get('model'):return
        hit=v.get('cache_read_input_tokens') or 0
        return (x['id'],stamp(x['timestamp']),p['model'],None,max(0,v['input_tokens']-hit),v['output_tokens'],hit,v.get('cache_creation_input_tokens'),0,0,None)
    if app=='dsh':
        if b'"usage"' not in line:return
        x=json.loads(line); d=x['data']; v=d.get('usage')
        if not v or x['type']!='assistant/message':return
        m=d['message']
        return (m['id'],stamp(x['time']),m['source']['model'],None,v.get('inputTokens'),v.get('outputTokens'),v.get('cacheReadTokens'),v.get('cacheWriteTokens'),0,0,None)

def scan(db,app,path,meta,prices,cutoff):
    fid=hashlib.sha256(str(path).encode()).hexdigest()
    old=db.execute('SELECT inode,mtime,pos,state FROM cursors WHERE file=?',(fid,)).fetchone()
    same=old and old[0]==meta.st_ino and meta.st_size>=old[2]
    if same and old[1]==meta.st_mtime_ns and old[2]==meta.st_size:return 0
    offset=old[2] if same else 0
    state=json.loads(old[3]) if same else {}
    session=path.parents[2].name if app=='agy' else path.stem[-36:]
    errors=0
    proc=None
    if app=='dsh':
        if not ZSTD:return 1
        proc=subprocess.Popen([ZSTD,'-dc',path],stdout=subprocess.PIPE,stderr=subprocess.DEVNULL)
        stream=proc.stdout
    else:
        stream=path.open('rb')
        stream.seek(offset)
    with stream:
        for line in stream:
            if not line.endswith(b'\n') and not proc:break
            offset+=len(line)
            try:
                item=usage(app,line,state)
                if not item:continue
                key,ms,model,effort,inp,out,hit,write,latency,first,tier=item
                ts=ms//1000
                if ts<cutoff or not model:continue
                inp,out,hit,write=[max(0,int(v or 0)) for v in (inp,out,hit,write)]
                if not inp+out+hit+write:continue
                read=max(0,inp-hit) if app=='codex' else inp
                base=re.sub(r'-(xhigh|high|medium|low|max)$','',model.lower())
                rates=prices.get(model.lower()) or prices.get(base)
                cost=None
                if rates:
                    a,b,c,d=rates
                    if model=='gpt-6.1-terra' and inp>272000:a*=2;b*=1.5;c*=2
                    cost=(read*a+out*b+hit*c+write*d)/1000000
                    if tier=='fast' and model=='gpt-6.3-astra':cost*=2
                rid='orbit:'+app+':'+hashlib.sha256((session+':'+str(key)).encode()).hexdigest()
                if ts==cutoff and db.execute('SELECT 1 FROM proxy_request_logs WHERE created_at=? AND app_type=? AND input_tokens=? AND output_tokens=? AND cache_read_tokens=?',(ts,app,inp,out,hit)).fetchone():continue
                db.execute('INSERT OR REPLACE INTO proxy_request_logs VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
                    (rid,ts,app,'_'+app+'_session',model,effort,None,first or None,latency,inp,out,hit,write,cost,1 if app=='codex' else 2,tier))
            except (ValueError,KeyError,TypeError,AttributeError,OverflowError): errors+=1
    if proc:
        if proc.wait():return errors+1
        offset=meta.st_size
    db.execute('INSERT OR REPLACE INTO cursors VALUES(?,?,?,?,?)',(fid,meta.st_ino,meta.st_mtime_ns,offset,json.dumps(state)))
    return errors

def collect():
    ROOT.mkdir(mode=0o700,parents=True,exist_ok=True)
    db=sqlite3.connect(DB)
    with db:
        db.execute("CREATE TABLE IF NOT EXISTS proxy_request_logs(request_id TEXT PRIMARY KEY,created_at INTEGER,app_type TEXT,provider_id TEXT,model TEXT,reasoning_effort TEXT,status_code INTEGER,first_token_ms INTEGER,latency_ms INTEGER,input_tokens INTEGER,output_tokens INTEGER,cache_read_tokens INTEGER,cache_creation_tokens INTEGER,total_cost_usd REAL,input_token_semantics INTEGER,pricing_tier TEXT)")
        db.execute("CREATE INDEX IF NOT EXISTS by_time ON proxy_request_logs(created_at)")
        db.execute("CREATE TABLE IF NOT EXISTS boundary(app_type TEXT,stamp INTEGER)")
        db.execute("CREATE TABLE IF NOT EXISTS prices(model_id TEXT PRIMARY KEY,inp REAL,out REAL,hit REAL,creation REAL)")
        if not db.execute('SELECT 1 FROM prices LIMIT 1').fetchone():
            db.executemany("INSERT INTO prices VALUES(?,?,?,?,?)",[
                ('gpt-6.3-astra',8,40,0.4,10),('gemini-4-neon',3,15,0.15,0),
                ('gemini-4-carbon',4,20,0.2,0),('gemini-4-hydrogen',1.5,7.5,0.075,0)])
    db.execute('PRAGMA journal_mode=WAL')
    db.execute('CREATE TABLE IF NOT EXISTS cursors(file TEXT PRIMARY KEY,inode,mtime,pos,state)')
    prices={k.lower():tuple(float(v or 0) for v in rates) for k,*rates in db.execute('SELECT * FROM prices')}
    cut=dict(db.execute('SELECT * FROM boundary'))
    errors=0
    with db:
        for app,p in sources():
            try:
                m=p.stat()
                cutoff=cut.get(app,0)
                if m.st_mtime<cutoff-60 or p.is_symlink() or not p.is_file():continue
                errors+=scan(db,app,p,m,prices,cutoff)
            except OSError:errors+=1
        db.execute('CREATE TABLE IF NOT EXISTS last_scan(id INTEGER PRIMARY KEY,stamp,errors)')
        db.execute('INSERT OR REPLACE INTO last_scan VALUES(1,?,?)',(int(time.time()),errors))
    db.close()
    return errors
if __name__=='__main__':
    os.umask(0o077)
    ROOT.mkdir(mode=0o700,parents=True,exist_ok=True)
    with (ROOT/'collector.lock').open('a') as lock:
        fcntl.flock(lock,fcntl.LOCK_EX)
        raise SystemExit(1 if collect() else 0)

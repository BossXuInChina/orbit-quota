"""Exercise a clean home with no external database, CLI login or session content."""
import os,tempfile,pathlib,json,sqlite3,subprocess,sys
from pathlib import Path
with tempfile.TemporaryDirectory() as folder:
    home=Path(folder)
    def save(path,events):
        path.parent.mkdir(parents=True,exist_ok=True)
        path.write_bytes(b''.join(json.dumps(e).encode()+b'\n' for e in events))
    def scan():
        subprocess.run([sys.executable,'-IB',str(Path('Resources/collect_usage.py').resolve())],env=dict(HOME=folder,PATH='/usr/bin:/bin'),check=True)
    f=home/'.codex/sessions/2026/12/29/rollout-synthetic.jsonl'
    def entry(n):
        return dict(type='event_msg',timestamp='2026-12-29T01:04:03.123Z',payload=dict(type='token_count',info=dict(total_token_usage=dict(total_tokens=n),last_token_usage=dict(input_tokens=100,cached_input_tokens=80,output_tokens=5))))
    save(f,[dict(type='event_msg',payload=dict(type='thread_settings_applied',thread_settings=dict(service_tier='priority'))),dict(type='turn_context',payload=dict(model='gpt-6.3-astra',effort='high')),entry(105),entry(105)])
    agy=dict(step_index=3,created_at='2026-12-29T01:04:02Z',model='gemini-4-neon-xhigh',input_tokens=3,output_tokens=2,cache_read_tokens=90,content='DO_NOT_STORE')
    for directory in ['.t3/userdata/providers/antigravity/foo/antigravity-acp','Library/Application Support/OrbitQuotaTrial/agy-test/.gemini/antigravity-cli']:
        save(home/directory/'brain/sample/.system_generated/logs/transcript_full.jsonl',[agy])
    save(home/'.workbuddy/projects/foo/session.jsonl',[dict(id='sample',timestamp=1798516211111,providerData=dict(model='test'),message=dict(usage=dict(input_tokens=100,output_tokens=4,cache_read_input_tokens=70)))])
    scan();scan()
    db=sqlite3.connect(home/'Library/Application Support/OrbitQuotaTrial/usage.sqlite')
    def count():return db.execute('select count(*) from proxy_request_logs').fetchone()[0]
    assert count()==3
    assert db.execute("select input_tokens from proxy_request_logs where app_type='workbuddy'").fetchone()[0]==30
    assert db.execute("select pricing_tier from proxy_request_logs where app_type='codex'").fetchone()[0]=='fast'
    assert 'DO_NOT_STORE' not in ''.join(db.iterdump())
    with f.open('ab') as out:out.write(json.dumps(entry(210)).encode())
    scan();assert count()==3
    with f.open('ab') as out:out.write(b'\n')
    scan();scan();assert count()==4
    print('PASS isolated home, no CC Switch, shared session deduplication, fast pricing, incremental partial lines, no message retention')

    compact=dict(type='compacted',timestamp='2026-12-29T01:04:07.000Z',payload=dict(compaction_response_id='test',latest_token_usage_record=dict(response_id='test',model='gpt-6.3-astra',usage=dict(input_tokens=120,output_tokens=6))))
    with f.open('a') as out:
        for rid in ['test','test','different']:
            compact['payload']['compaction_response_id']=rid
            out.write(json.dumps(compact)+'\n')
    scan();scan();assert count()==5
    print('PASS compacted usage counted exactly once')

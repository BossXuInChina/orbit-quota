"""Check local versions; install only the exact tool explicitly selected by the user."""
import json, os, re, subprocess, sys
from pathlib import Path

home=Path.home()
prefix=home/'.homebrew'
env=dict(os.environ, PATH=f'{prefix}/bin:{home}/.local/bin:/usr/bin:/bin:/usr/sbin:/sbin')
tools={'codex':prefix/'bin/codex','agy':home/'.local/bin/agy','grok':home/'.local/bin/grok'}
npm=prefix/'bin/npm'
def run(*args,install=False):
    p=subprocess.run(args,env=env,cwd=home,stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL if install else subprocess.PIPE,stderr=subprocess.DEVNULL,timeout=240 if install else 24,check=True)
    return '' if install else p.stdout.decode().strip()

def version(raw):
    m=re.search(r'(?<![\d.])\d+\.\d+\.\d+(?:-[a-zA-Z0-9.-]+)?',raw)
    if not m: raise ValueError()
    return m.group()

def latest(key):
    if key=='codex':
        if not tools[key].resolve().is_relative_to(prefix/'lib/node_modules/@openai/codex'):raise ValueError()
        raw=run(npm,'view','@openai/codex@latest','version','--fetch-retries=0','--fetch-timeout=12000','--registry=https://registry.npmjs.org')
    elif key=='grok':
        raw=json.loads(run(tools[key],'update','--check','--json'))['latestVersion']
    else:
        arch='arm64' if os.uname().machine=='arm64' else 'amd64'
        raw=json.loads(run('/usr/bin/curl','-q','-fsS','--max-time','15','https://antigravity-cli-auto-updater-974169037036.us-central1.run.app/manifests/darwin_'+arch+'.json'))['version']
    if not re.fullmatch(r'\d+\.\d+\.\d+',raw):raise ValueError()
    return raw

def newer(a,b):
    return not '-' in b and tuple(map(int,a.split('.')))>tuple(map(int,b.split('.')))

def main(key,target=None):
    tool=tools[key]
    result={'state':'missing','current':'','latest':''}
    try:
        local=version(run(tool,'--version'))
        result.update(current=local,state='offline')
        new=latest(key)
        result.update(latest=new,state='available' if newer(new,local) else 'current')
        if target and result['state']=='available':
            result['state']='changed'
            if target!=new:return result
            result['state']='failed'
            if key=='codex':
                run(npm,'install','-g','--prefix',str(prefix),'@openai/codex@'+new,'--registry=https://registry.npmjs.org','--no-audit','--no-fund',install=True)
            elif key=='grok':run(tool,'update','--version',new,install=True)
            else:run(tool,'update',install=True)
            actual=version(run(tool,'--version'))
            result.update(current=actual,state='updated' if actual==new else 'failed')
    except (OSError,ValueError,KeyError,subprocess.SubprocessError):pass
    return result
if __name__=='__main__':print(json.dumps(main(*sys.argv[1:])))

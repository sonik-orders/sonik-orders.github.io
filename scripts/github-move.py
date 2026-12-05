"""Move the existing repository to the owner's approved neutral organization."""
import json,os,subprocess,urllib.request,urllib.error,time
from pathlib import Path
root=Path(__file__).resolve().parents[1]
environment={**os.environ,'GCM_INTERACTIVE':'never','GIT_TERMINAL_PROMPT':'0'}
credential=subprocess.run(['git','credential','fill'],input='protocol=https\nhost=github.com\n\n',text=True,capture_output=True,check=True,env=environment)
values=dict(line.split('=',1) for line in credential.stdout.splitlines() if '=' in line)
token=values['password']
def api(path,body=None,method=None,allowed=()):
    headers={'Authorization':'Bearer '+token,'Accept':'application/vnd.github+json','X-GitHub-Api-Version':'2026-03-10','User-Agent':'showroom-orders-move'}
    req=urllib.request.Request('https://api.github.com'+path,data=None if body is None else json.dumps(body).encode(),headers=headers,method=method)
    try:
        with urllib.request.urlopen(req,timeout=30) as response:
            data=response.read();return json.loads(data) if data else None
    except urllib.error.HTTPError as error:
        if error.code in allowed:return None
        try:message=json.loads(error.read()).get('message','API error')
        except Exception:message='API error'
        raise RuntimeError(f'GitHub {method or "GET"} {path}: HTTP {error.code}, {message}') from None
def git(*args):
    result=subprocess.run(['git',*args],cwd=root,env=environment,text=True,capture_output=True)
    if result.returncode:raise RuntimeError('Git operation failed: '+result.stderr[-1500:])
    return result.stdout.strip()
metadata_path=root/'.github-project.json'
metadata=json.loads(metadata_path.read_text(encoding='utf-8'))
owner='sonik-orders';repo=owner+'.github.io';target='/repos/'+owner+'/'+repo
org=api('/orgs/'+owner)
if org.get('type')!='Organization':raise RuntimeError('Target must be the approved organization.')
existing=api(target,allowed=(404,))
pending_path=root/'.github-move.json'
if existing is None:
    pending=json.loads(pending_path.read_text()) if pending_path.exists() else {}
    if not pending.get('requested'):
        source='/repos/'+metadata['owner']+'/'+metadata['repo']
        current=api(source)
        if current['id']!=metadata['repository_id'] or not current.get('permissions',{}).get('admin'):raise RuntimeError('Source repository or administration permission differs.')
        pending={'requested':True,'source':source,'target':target,'repository_id':current['id']}
        pending_path.write_text(json.dumps(pending),encoding='utf-8')
        try:api(source+'/transfer',{'new_owner':owner,'new_name':repo},'POST')
        except RuntimeError:
            pending['requested']=False;pending_path.write_text(json.dumps(pending),encoding='utf-8');raise
        print('Repository transfer requested.',flush=True)
    for attempt in range(15):
        existing=api(target,allowed=(404,))
        if existing is not None:break
        time.sleep(2)
    if existing is None:raise RuntimeError('Transfer is still pending. Run this helper again to resume; it will not issue another transfer request.')
if existing['id']!=metadata['repository_id']:raise RuntimeError('Target name belongs to another repository; refusing to replace it.')
metadata.update({'owner':owner,'repo':repo,'url':existing['html_url'],'site_url':'https://sonik-orders.github.io/'})
metadata_path.write_text(json.dumps(metadata,indent=2),encoding='utf-8')
git('remote','set-url','origin','https://github.com/'+owner+'/'+repo+'.git')
pages=api(target+'/pages',allowed=(404,))
if pages is None:api(target+'/pages',{'build_type':'workflow'},'POST')
elif pages.get('build_type')!='workflow':api(target+'/pages',{'build_type':'workflow'},'PUT')
git('push','--set-upstream','origin','main')
api(target+'/actions/workflows/pages.yml/dispatches',{'ref':'main'},'POST')
metadata['commit']=git('rev-parse','HEAD');metadata_path.write_text(json.dumps(metadata,indent=2),encoding='utf-8')
print(json.dumps(metadata))

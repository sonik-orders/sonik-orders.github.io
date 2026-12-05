"""Publish through an already authorized Git credential manager. No token files."""
import json, os, subprocess, urllib.request, urllib.error
from pathlib import Path
root=Path(__file__).resolve().parents[1]
environment={**os.environ,'GCM_INTERACTIVE':'never','GIT_TERMINAL_PROMPT':'0'}
credential=subprocess.run(['git','credential','fill'],input='protocol=https\nhost=github.com\n\n',text=True,capture_output=True,check=True,env=environment)
values=dict(line.split('=',1) for line in credential.stdout.splitlines() if '=' in line)
token=values.get('password')
if not token:raise RuntimeError('No authorized GitHub credential is available.')
def api(path,body=None,method=None,allowed=()):
    headers={'Authorization':'Bearer '+token,'Accept':'application/vnd.github+json','X-GitHub-Api-Version':'2026-03-10','User-Agent':'showroom-orders-setup'}
    req=urllib.request.Request('https://api.github.com'+path,data=None if body is None else json.dumps(body).encode(),headers=headers,method=method)
    try:
        with urllib.request.urlopen(req,timeout=60) as response:
            data=response.read();return json.loads(data) if data else None
    except urllib.error.HTTPError as error:
        if error.code in allowed:return None
        try:message=json.loads(error.read()).get('message','API error')
        except Exception:message='API error'
        raise RuntimeError(f'GitHub {method or "GET"} {path}: HTTP {error.code}, {message}') from None
user=api('/user');owner=user['login']
metadata_path=root/'.github-project.json'
if metadata_path.exists():
    metadata=json.loads(metadata_path.read_text(encoding='utf-8'));repo=metadata['repo']
    owner=metadata['owner']
    existing_repository=api('/repos/'+owner+'/'+repo)
    if not existing_repository.get('permissions',{}).get('admin'):raise RuntimeError('Repository administration is required to configure Pages.')
else:
    repo='showroom-orders'
    if api('/repos/'+owner+'/'+repo,allowed=(404,)) is not None:
        repo='showroom-orders-test'
        if api('/repos/'+owner+'/'+repo,allowed=(404,)) is not None:raise RuntimeError('Repository names are taken. Choose a new name before creating one.')
    created=api('/user/repos',{'name':repo,'description':'Test warehouse/showroom ordering system','private':False,'auto_init':False,'has_issues':True},'POST')
    metadata={'owner':owner,'repo':repo,'repository_id':created['id'],'url':created['html_url']}
    metadata_path.write_text(json.dumps(metadata,indent=2),encoding='utf-8')
def git(*args):
    result=subprocess.run(['git',*args],cwd=root,env=environment,text=True,capture_output=True)
    if result.returncode:raise RuntimeError('Git operation failed: '+result.stderr[-1500:])
    return result.stdout.strip()
git('add','.')
if subprocess.run(['git','diff','--cached','--quiet'],cwd=root).returncode:
    git('-c','user.name=Codex','-c','user.email=codex@users.noreply.github.com','commit','-m','Build showroom and warehouse ordering system')
remote='https://github.com/'+owner+'/'+repo+'.git'
existing=subprocess.run(['git','remote','get-url','origin'],cwd=root,capture_output=True,text=True)
if existing.returncode:git('remote','add','origin',remote)
elif existing.stdout.strip()!=remote:raise RuntimeError('Existing Git remote differs from the selected repository.')
git('push','--set-upstream','origin','main')
path='/repos/'+owner+'/'+repo+'/pages'
pages=api(path,allowed=(404,))
if pages is None:api(path,{'build_type':'workflow'},'POST')
elif pages.get('build_type')!='workflow':api(path,{'build_type':'workflow'},'PUT')
api('/repos/'+owner+'/'+repo+'/actions/workflows/pages.yml/dispatches',{'ref':'main'},'POST')
metadata['site_url']='https://'+owner.lower()+'.github.io/'+('' if repo.lower()==owner.lower()+'.github.io' else repo+'/')
metadata['commit']=git('rev-parse','HEAD')
metadata_path.write_text(json.dumps(metadata,indent=2),encoding='utf-8')
print(json.dumps(metadata))

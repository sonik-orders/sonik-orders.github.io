"""One-time operator helper. Receives credentials on stdin, never in argv/logs."""
import sys, json, urllib.request, urllib.error, getpass, base64
from pathlib import Path
envelope=getpass.getpass('Ready for private provisioning envelope (input hidden): ')
config=json.loads(base64.b64decode(envelope.split('_',1)[1].rsplit('_',1)[0]))
base=config['url'];key=config['publishable_key']
def request(path,body=None,token=None,extra=None,method=None,expected=None):
    headers={'apikey':key,'Content-Type':'application/json'}
    if token:headers['Authorization']='Bearer '+token
    headers.update(extra or {})
    req=urllib.request.Request(base+path,data=None if body is None else json.dumps(body).encode(),headers=headers,method=method)
    try:
        with urllib.request.urlopen(req,timeout=60) as response:
            data=response.read();return json.loads(data) if data else None
    except urllib.error.HTTPError as error:
        if expected and error.code in expected:return {'blocked':error.code}
        # Do not log request headers, tokens, passwords or upstream request URLs.
        try:detail=json.loads(error.read()).get('error','API request failed')
        except Exception:detail='API request failed'
        raise RuntimeError(f'{path.split("?")[0]}: HTTP {error.code}, {detail}') from None
manager=config['manager'];warehouse=config['warehouse']
if config.get('bootstrap_key'):
    request('/functions/v1/staff-admin',{'action':'bootstrap',**manager},extra={'x-bootstrap-key':config['bootstrap_key']})
session=request('/auth/v1/token?grant_type=password',{'email':manager['login']+'@showroom.invalid','password':manager['password']})
mt=session['access_token']
profiles=request('/rest/v1/profiles?select=id,login,role,active',token=mt)
if not any(p['login']==warehouse['login'] for p in profiles):request('/functions/v1/staff-admin',{'action':'create',**warehouse},token=mt)
ws=request('/auth/v1/token?grant_type=password',{'email':warehouse['login']+'@showroom.invalid','password':warehouse['password']})
wt=ws['access_token']
profiles=request('/rest/v1/profiles?select=id,login,role,active',token=mt)
assert any(p['login']==manager['login'] and p['role']=='manager' for p in profiles)
assert any(p['login']==warehouse['login'] and p['role']=='warehouse' for p in profiles)
request('/rest/v1/rpc/integration_status',{},token=mt)
assert request('/functions/v1/staff-admin',{'action':'set_active','id':'bad','active':False},token=wt,expected=[403])['blocked']==403
assert request('/rest/v1/orders?select=id',expected=[401,403])['blocked'] in [401,403]
assert request('/rest/v1/profiles?id=eq.'+profiles[0]['id'],{'role':'manager'},token=wt,method='PATCH',expected=[401,403])['blocked'] in [401,403]
path=Path(config['credentials_path'])
text='ШОУРУМ × СКЛАД — ДОСТУП\n\nАдрес сайта: будет добавлен после публикации.\n\n'
for account in [manager,warehouse]:
    text+=f'{account["name"]}\nЛогин: {account["login"]}\nПароль: {account["password"]}\n\n'
text+='Первичные пароли можно сменить в разделе «Мой пароль».\nМенеджер создаёт отдельные учётные записи сотрудникам в разделе «Сотрудники».\nНе загружать этот файл в GitHub и не отправлять в общий чат.\n'
path.parent.mkdir(parents=True,exist_ok=True);path.write_text(text,encoding='utf-8')
print('PASS: both roles can sign in; manager RPC works; warehouse administration and direct profile writes are blocked; anonymous order reads are blocked.')
print('Credentials saved to the requested private local deliverable.')

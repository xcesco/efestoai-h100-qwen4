import json, math, os, time
from pathlib import Path
def metrics(line):
    try:
        ev=json.loads(line)
        u=ev['usage']
        fields={k:u[k] for k in ('prompt_tokens','completion_tokens','ttft_ms','decode_tps')}
        fields['prefix_reused_tokens']=u.get('prompt_tokens_details',{}).get('cached_tokens',0)
        if not all(type(v) in (float,int) and math.isfinite(v) and v>=0 for v in fields.values()):
            return None
        reason=ev.get('finish_reason')
        if reason not in ('stop','length','tool_calls','content_filter'): reason='unknown'
        return 'INFO completed generation id=req-'+str(int(ev['unix_ns']))+' '+ ' '.join(
            f'{k}={v:.6f}' if isinstance(v,float) else f'{k}={v}' for k,v in fields.items()
        )+' finish_reason='+reason+'\n'
    except (ValueError,TypeError,KeyError,AttributeError,OverflowError):
        return None

import secrets, hmac, threading
from http.cookies import SimpleCookie
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
from urllib.parse import parse_qs

LOGIN="""<!doctype html><html lang="it"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>EfestoAI · PerenceUI</title>
<style>body{background:#0b1524;color:#edf6ff;font:16px system-ui;display:grid;place-items:center;min-height:96vh}form{background:#152338;padding:2rem;border:1px solid #34506f;border-radius:20px;width:min(78vw,360px)}small{color:#5ce4c5;letter-spacing:2px}h1{margin:.5rem 0 1.5rem}input,button{box-sizing:border-box;width:100%;padding:14px;border:0;border-radius:7px;margin-top:12px;font:inherit}button{background:#5ce4c5;color:#142134;font-weight:bold;cursor:pointer}p{color:#ffb990}</style>
<form method="post" action="/ui/login"><small>EFESTOAI · H100 NVL</small><h1>PerenceUI</h1><label>Token API<input name="token" type="password" maxlength="160" autocomplete="current-password" required autofocus></label><button>Accedi</button>ERROR</form></html>"""
COOKIE_HTTPS='__Secure-perence'
COOKIE_HTTP='perence-http'
TTL=8*3600
sessions={}
lock=threading.Lock()

def relay(folder):
    f=None
    partial=b''
    while True:
        try:
            src=folder/'current'
            st=src.stat()
            if f is None or os.fstat(f.fileno()).st_ino!=st.st_ino or f.tell()>st.st_size:
                if f: f.close()
                f=src.open('rb')
                if st.st_mtime<started: f.seek(0,2)
                partial=b''
            data=f.read(65536)
            if not data:
                time.sleep(.15)
                continue
            *lines,partial=(partial+data).split(b'\n')
            if len(partial)>1048576: partial=b''
            for line in lines:
                row=metrics(line)
                if row:
                    dest=Path('/feed/usage.log')
                    if dest.exists() and dest.stat().st_size>8*1024*1024:
                        dest.replace(dest.with_suffix('.old'))
                    with dest.open('a') as out: out.write(row)
        except FileNotFoundError: time.sleep(.3)
        except OSError as e:
            print('Feed metriche:',e,flush=True)
            time.sleep(3)

class Handler(BaseHTTPRequestHandler):
    def log_message(self,*a): pass
    def reply(self,status,html='',cookie=None,redirect=None):
        data=html.encode()
        self.send_response(status)
        self.send_header('Content-Type','text/html; charset=utf-8')
        self.send_header('Cache-Control','no-store')
        self.send_header('Content-Length',str(len(data)))
        if redirect: self.send_header('Location',redirect)
        if cookie is not None:
            scheme=self.headers.get('X-Original-Proto')
            name=COOKIE_HTTPS if scheme=='https' else COOKIE_HTTP
            secure='; Secure' if scheme=='https' else ''
            self.send_header('Set-Cookie',f'{name}={cookie}; Path=/ui/; HttpOnly; SameSite=Strict{secure}; Max-Age={TTL if cookie else 0}')
        self.end_headers()
        if data: self.wfile.write(data)
    def handle_route(self):
        path=self.path.partition('?')[0].strip()
        bearer=hmac.compare_digest(self.headers.get('Authorization','').encode(),b'Bearer '+token)
        if path=='/check-api': return self.reply(204 if bearer else 401)
        origin=self.headers.get('Origin')
        scheme=self.headers.get('X-Original-Proto')
        if scheme not in ('http','https'): return self.reply(403)
        if origin and origin!=scheme+'://'+self.headers.get('X-Original-Host',''):
            return self.reply(403)
        if self.headers.get('Sec-Fetch-Site')=='cross-site' and path!='/login':
            return self.reply(403)
        cookies=SimpleCookie()
        try: cookies.load(self.headers.get('Cookie',''))
        except Exception: pass
        name=COOKIE_HTTPS if scheme=='https' else COOKIE_HTTP
        sid=cookies[name].value if name in cookies else ''
        session_key=(scheme,sid)
        now=time.monotonic()
        if path=='/check-ui':
            with lock: valid=sessions.get(session_key,0)>now
            return self.reply(204 if bearer or valid else 401)
        if path=='/logout':
            with lock: sessions.pop(session_key,None)
            return self.reply(303,cookie='',redirect='/ui/login')
        if path!='/login': return self.reply(404)
        if self.command=='GET': return self.reply(200,LOGIN.replace('ERROR',''))
        try: size=int(self.headers.get('Content-Length','0'))
        except ValueError: size=0
        if not 0<size<=2048: return self.reply(400)
        candidate=parse_qs(self.rfile.read(size).decode(errors='replace')).get('token',[''])[0].strip()
        if not hmac.compare_digest(candidate.encode(),token):
            return self.reply(401,LOGIN.replace('ERROR','<p>Token non valido</p>'))
        fresh=secrets.token_urlsafe(32)
        with lock:
            for k in list(sessions):
                if sessions[k]<=now or k==session_key: del sessions[k]
            if len(sessions)>=1024: del sessions[next(iter(sessions))]
            sessions[(scheme,fresh)]=now+TTL
        self.reply(303,cookie=fresh,redirect='/ui/')
    do_GET=do_POST=do_HEAD=handle_route

# EfestoAI H100 distribution: the token path is configurable (the installer
# mounts <install-dir>/secrets at /run/secrets and sets
# TOKEN_FILE=/run/secrets/api-key) and is hot-reloaded on mtime change, so
# `install.sh --rotate-token` needs no container restart (the unified stack
# read /token once at startup).
TOKEN_FILE=os.environ.get('TOKEN_FILE','/token')

def watch_token(path):
    global token
    last=None
    while True:
        try:
            st=path.stat()
            if last is not None and st.st_mtime_ns!=last:
                fresh=path.read_bytes().strip()
                if len(fresh)>=32: token=fresh
            last=st.st_mtime_ns
        except OSError:
            pass
        time.sleep(2)

if __name__=='__main__':
    token=Path(TOKEN_FILE).read_bytes().strip()
    if len(token)<32: raise SystemExit('Token mancante o troppo corto')
    started=time.time()
    threading.Thread(target=relay,args=(Path('/events'),),daemon=True).start()
    threading.Thread(target=watch_token,args=(Path(TOKEN_FILE),),daemon=True).start()
    ThreadingHTTPServer(('127.0.0.1',9100),Handler).serve_forever()

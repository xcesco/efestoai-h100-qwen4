"""Perence --timings and PERENCE_LOG_USAGE reader. No Docker or network access."""
import ctypes as c
import json, math, os, time, statistics
from collections import deque
from pathlib import Path

def ratio(a,b):
    return round(a/b,3) if b else None

def num(x):
    return isinstance(x,(int,float)) and not isinstance(x,bool) and math.isfinite(x) and x>=0

def nvml():
    try:
        lib=c.CDLL('libnvidia-ml.so.1')
        h=c.c_void_p()
        if lib.nvmlInit_v2() or lib.nvmlDeviceGetHandleByIndex_v2(0,c.byref(h)):return None
        def read():
            power=c.c_uint()
            if not lib.nvmlDeviceGetEnforcedPowerLimit(h,c.byref(power)):
                return power.value/1000
        read()
        return read
    except (OSError,AttributeError):return None

class State:
    def __init__(self,slots):
        self.slots=slots
        self.steps=deque(maxlen=20000)
        self.recent=deque(maxlen=32)
        self.last=0
        self.lastDecode=0
        self.batch=0
        self.group=None
        self.groups=deque(maxlen=14)
        self.errors=0

    def step(self,ts,d):
        if not num(ts) or not num(d.get('emitted')):return
        b=d.get('batch',0)
        if not num(b):return
        self.last=ts
        self.batch=b
        self.steps.append((ts,d['emitted'],b))
        if b:self.lastDecode=ts

    def complete(self,event):
        u=event['usage']
        end=event['unix_ns']/1e9
        n=u['completion_tokens']
        tt=u.get('ttft_ms')
        rate=u.get('decode_tps')
        if not all(map(num,[end,n,tt,rate])) or not rate or not n:return
        start=end-(n-1)/rate-tt/1000
        details=u.get('completion_tokens_details') or {}
        a=details.get('accepted_prediction_tokens')
        k=details.get('checked_prediction_tokens')
        valid=num(a) and num(k) and 0<=a<=k and k>0
        prompt=u.get('prompt_tokens')
        cached=(u.get('prompt_tokens_details') or {}).get('cached_tokens')
        reasoning=details.get('reasoning_tokens')
        entry=dict(end=end,tokens=n,prompt=prompt if num(prompt) else None,
            cached=cached if num(cached) else None,ttft=round(tt,3),tps=round(rate,2),
            reasoning=reasoning if num(reasoning) else None,
            accepted=a if valid else None,checked=k if valid else None,
            acceptance=ratio(100*a,k) if valid else None,
            finish=event.get('finish_reason') if event.get('finish_reason') in ('stop','length','tool_calls') else 'other')
        self.recent.appendleft(entry)
        # Reconstruct the union of overlapping server intervals, never multiply one rate by B.
        g=self.group
        if not g or start>=g['end'] or end<=g['start']:
            g=self.group=dict(start=start,end=end,tokens=0,count=0)
            self.groups.appendleft(g)
        g.update(start=min(g['start'],start),end=max(g['end'],end),tokens=g['tokens']+n,count=g['count']+1)
        g['tps']=ratio(g['tokens'],g['end']-g['start'])

    def snapshot(self,now):
        while self.steps and self.steps[0][0]<=now-1:self.steps.popleft()
        active=bool(self.last and 0<=now-self.last<.75)
        checked=sum(x['checked'] or 0 for x in self.recent)
        accepted=sum(x['accepted'] or 0 for x in self.recent)
        tt=sorted(x['ttft'] for x in self.recent)
        return dict(ts=now,slots=self.slots,phase=('decode' if self.batch else 'prefill') if active else 'quiet',
            batch=self.batch if active else 0,seen=bool(self.last),errors=self.errors,
            tps=sum(x[1] for x in self.steps),peakBatch=max((x[2] for x in self.steps),default=0),
            last=self.recent[0] if self.recent else None,group=self.group,groups=list(self.groups),
            recent=list(self.recent)[:8],count=len(tt),acceptance=ratio(100*accepted,checked),
            p50=round(statistics.median(tt),2) if tt else None,p95=tt[math.ceil(.95*len(tt))-1] if tt else None)

class Tail:
    def __init__(self,path):
        self.path=path
        self.fp=None
        self.partial=b''
        if path.exists():
            self.fp=path.open('rb')
            self.fp.seek(0,2)
    def poll(self):
        try: st=self.path.stat()
        except FileNotFoundError:return
        if self.fp is None or os.fstat(self.fp.fileno()).st_ino!=st.st_ino or self.fp.tell()>st.st_size:
            if self.fp:
                yield from self.read()
                self.fp.close()
            self.fp=self.path.open('rb')
            self.partial=b''
        yield from self.read()
    def read(self):
        data=self.fp.read(2**20)
        if data:
            *lines,self.partial=(self.partial+data).split(b'\n')
            if len(self.partial)>65536:self.partial=b''
            yield from lines

def main(folder=Path('/events'),public=Path('/public')):
    state=State(int(os.getenv('SLOTS','4')))
    timings=Tail(folder/'steps')
    usage=Tail(folder/'current')
    power=nvml()
    print('H100 metrics ready. NVML',bool(power),flush=True)
    deadline=0
    while True:
        for reader in [timings,usage]:
            for row in reader.poll():
                try:
                    if reader is timings:
                        when,raw=row.split(b' ',1)
                        state.step(float(when),json.loads(raw))
                    else:state.complete(json.loads(row))
                except (KeyError,ValueError,TypeError,AttributeError,OverflowError):
                    state.errors+=1
        now=time.monotonic()
        if now>=deadline:
            data=state.snapshot(time.time())
            data['enforcedW']=power() if power else None
            tmp=public/'.next'
            tmp.write_text(json.dumps(data,allow_nan=False,separators=(',',':')))
            tmp.replace(public/'live.json')
            deadline=now+(.2 if data['phase']!='quiet' or data['tps'] else 1)
        time.sleep(.045)
# EfestoAI H100 distribution: accept optional positional overrides
# (EVENTS_DIR PUBLIC_DIR) so the single-container entrypoint can point the
# live feed at /web/efesto inside the image; no args = the unified-stack
# defaults (/events, /public).
if __name__=='__main__':
    import sys
    main(*[Path(a) for a in sys.argv[1:]])

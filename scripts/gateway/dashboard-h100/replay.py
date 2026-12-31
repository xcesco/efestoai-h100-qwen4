"""Verifica offline con un archivio generato da benchmark-perence-https.py."""
import csv,json,sys,zipfile,statistics
from live import State
with zipfile.ZipFile(sys.argv[1]) as z:
    rows=list(csv.DictReader(z.read('requests.csv').decode().splitlines()))
    batches=json.loads(z.read('batches.json'))
print('Batch  Client  HTTPS tok/s  Server stimati  Scarto %')
for number,b in enumerate(batches,1):
    s=State(4)
    start=1800000000
    data=[r for r in rows if int(r['batch'])==number]
    def end(r): return start+float(r['offset_ms'])/1000+float(r['seconds'])
    for r in sorted(data,key=end):
        s.complete(dict(unix_ns=int(end(r)*1e9),finish_reason=r['finish'],usage=dict(
            prompt_tokens=int(r['input_tokens']),completion_tokens=int(r['tokens']),
            ttft_ms=float(r['ttft_ms']),decode_tps=float(r['decode_tps']),
            prompt_tokens_details=dict(cached_tokens=int(r['cached'])),
            completion_tokens_details=dict(reasoning_tokens=int(r['reasoning']),
            checked_prediction_tokens=int(r['checked']),accepted_prediction_tokens=int(r['accepted'])))))
    real=b['total_tps']
    rate=s.group['tps']
    print(f"{number:5}  {len(data):6}  {real:11.2f}  {rate:14.2f}  {(rate/real-1)*100:8.2f}")
    if len(s.groups)>1: print('Intervalli separati, ultimo gruppo soltanto')

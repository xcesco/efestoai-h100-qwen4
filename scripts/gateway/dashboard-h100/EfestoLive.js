const fmt=(n,d=0)=>Number.isFinite(n)?n.toLocaleString("en-US",{minimumFractionDigits:d,maximumFractionDigits:d}):"—";
const pct=n=>Number.isFinite(n)?fmt(n,1)+"%":"—";
const time=n=>new Date(n*1000).toLocaleTimeString("it-IT",{hour12:false});
export function mountLive(root,notify){
  root.innerHTML=`
  <style>
  .efH{--a:#08796a;--b:#3367b1;--ln:color-mix(in srgb,currentColor 13%,transparent);font:inherit;font-variant-numeric:tabular-nums;padding:16px 18px;min-width:0}
  [data-theme="dark"] .efH{--a:#61dabb;--b:#85baff}
  .efH header,.efH summary{display:flex;align-items:center;gap:12px;flex-wrap:wrap;font-size:13px}
  .efH header b{font-size:15px}.efH header i{display:inline-block;width:8px;height:8px;margin-right:6px;border-radius:50%;background:currentColor}
  .efH header span{color:var(--a);font-weight:600}.efH header small{font-size:12px;color:var(--muted,#737680);margin-left:auto}
  .efH .ef-grid{display:grid;grid-template-columns:repeat(6,minmax(0,1fr));gap:10px;margin:12px 0}
  .efH .ef-cell{display:flex;flex-direction:column;justify-content:flex-start;gap:5px;border:1px solid var(--ln);border-radius:13px;padding:12px;min-width:0}
  .efH .ef-cell:first-child{color:var(--a);background:color-mix(in srgb,var(--a) 6%,transparent)}
  .efH .ef-cell:nth-child(2){color:var(--b)}
  .efH .ef-cell span{font-size:12px;font-weight:600}
  .efH .ef-cell b{font-size:clamp(17px,1.3vw,23px);line-height:1.2}
  .efH .ef-cell small{min-height:2.5em;line-height:1.25;font-size:12px;color:var(--muted,#737680);overflow-wrap:anywhere}
  .efH summary{list-style:none;cursor:pointer;padding:4px 0}.efH summary:before{content:'▸';color:var(--a)}
  .efH details[open] summary:before{content:'▾'}.efH summary span{margin-left:auto}
  .efH .ef-scroll{overflow:auto}.efH table{width:100%;border-collapse:collapse;white-space:nowrap;font-size:13px;margin:12px 0}
  .efH th,.efH td{padding:9px 10px;text-align:right;border-bottom:1px solid var(--ln)}
  .efH th:first-child,.efH td:first-child{text-align:left}.efH th{font-weight:600;color:var(--muted,#737680)}
  .efH p{font-size:12px;line-height:1.55;margin:6px 0}
  @media(max-width:1220px){.efH .ef-grid{grid-template-columns:repeat(3,minmax(0,1fr))}}
  @media(max-width:670px){.efH .ef-grid{grid-template-columns:repeat(2,minmax(0,1fr))}.efH{padding:12px}.efH header small,.efH summary span{margin-left:0}}
  </style>
  <div class="efH card-surface">
    <header><b>Qwen4 · H100 NVL</b><span><i></i><strong>Connecting</strong></span><small></small></header>
    <div class="ef-grid"></div>
    <details><summary>Completed requests <span></span></summary>
    <div class="ef-scroll"><table><thead><tr><th>Finished</th><th>Input</th><th>Cached</th><th>Output</th><th>Reasoning</th><th>TTFT ms</th><th>Decode tok/s</th><th>Accepted / checked</th><th>Acceptance</th><th>Finish</th></tr></thead><tbody></tbody></table></div>
    <b>Recent groups · estimated server throughput</b>
    <div class="ef-scroll"><table><thead><tr><th>Finished</th><th>Responses</th><th>Output tokens</th><th>Interval</th><th>Total tok/s</th></tr></thead><tbody class="groups"></tbody></table></div>
    <p>Live throughput counts emissions over the last second. Batch is the latest decode group, not queued requests. The completed group estimate uses overlapping server intervals reconstructed from TTFT, decode rate and finish time. It can change as more requests finish. Client benchmarks include network time.</p>
    </details>
  </div>`;
  const el=s=>root.querySelector(s);
  for(const name of ["Total · last 1 s","Decode batch","Last response","Last TTFT","DFlash2 · last","Reasoning · last"]){
    const c=document.createElement("div");c.className="ef-cell";
    c.innerHTML="<span></span><b>—</b><small>Waiting for data</small>";
    c.children[0].textContent=name;el(".ef-grid").append(c);
  }
  let timer,stopped=false,prev=0,changed=0,lastRow,controller,failures=0;
  const put=(element,value)=>{if(element.textContent!==value)element.textContent=value};
  const text=(selector,value)=>put(el(selector),value);
  function paint(d){
    const r=d?.last,g=d?.group;
    const valid=d?.seen;
    const set=(i,v,h)=>{const a=el('.ef-grid').children[i].children;put(a[1],v);put(a[2],h)};
    text("header strong",!d?"Feed unavailable":d.phase==="quiet"?(valid?"No recent steps":"Waiting for timings"):d.phase==="prefill"?"Prefill":"Decoding");
    const tone=d && d.phase!=="quiet"?"var(--a)":"var(--muted)";
    if(el("header span").style.color!==tone)el("header span").style.color=tone;
    text("header small",d?("Server "+time(d.ts)+" · "+fmt(d.slots)+" slots"+(d.errors?" · "+d.errors+" invalid records":"")):"Check telemetry service");
    set(0,valid?fmt(d.tps)+" tok/s":"—",valid?"All decode groups":"Awaiting --timings");
    set(1,valid?fmt(d.batch)+" / "+fmt(d.slots):"—",valid?"Peak in 1 s · "+fmt(d.peakBatch):"No batch sample");
    set(2,r?fmt(r.tps,1)+" tok/s":"—",r?fmt(r.tokens)+" tok · "+time(r.end):"No completed request");
    set(3,r&&r.ttft!=null?fmt(r.ttft,2)+" ms":"—",r?"P50 "+fmt(d.p50,1)+" · P95 "+fmt(d.p95,1)+" ms":"Server TTFT");
    set(4,pct(r?.acceptance),r&&r.checked?fmt(r.accepted)+" / "+fmt(r.checked)+" checked":"Accepted / checked");
    set(5,fmt(r?.reasoning),r?fmt(r.tokens)+" total · "+r.finish:"Output tokens");
    text("summary span",g?"Overlapping responses · "+g.count+" finished · ≈ "+fmt(g.tps,1)+" tok/s · "+pct(d.acceptance)+" accepted (last "+d.count+")":"Waiting for completions");
    if(lastRow!==r?.end){
      lastRow=r?.end;el('tbody').replaceChildren();
      el('.groups').replaceChildren();
      for(const row of d?.groups??[]){
        const tr=el('.groups').insertRow();
        for(const v of [time(row.end),row.count,fmt(row.tokens),fmt(row.end-row.start,3)+' s',fmt(row.tps,1)])tr.insertCell().textContent=v;
      }
      for(const row of d?.recent??[]){
        const tr=el('tbody').insertRow();
        for(const v of [time(row.end),fmt(row.prompt),fmt(row.cached),fmt(row.tokens),fmt(row.reasoning),fmt(row.ttft,2),fmt(row.tps,1),row.checked?fmt(row.accepted)+" / "+fmt(row.checked):"—",pct(row.acceptance),row.finish]) tr.insertCell().textContent=v;
      }
    }
  }
  async function poll(){
    controller=new AbortController();
    const timeout=setTimeout(()=>controller.abort(),3000);
    try{
      const res=await fetch("/ui/efesto/live.json",{cache:"no-store",credentials:"same-origin",signal:controller.signal});
      if(!res.ok)throw Error();
      const d=await res.json();
      if(stopped)return;
      if(!d.ts)throw Error();
      const fresh=d.ts!==prev;
      if(fresh){prev=d.ts;changed=performance.now()}
      if(performance.now()-changed>4500)throw Error();
      if(fresh || failures){paint(d);notify(d)}
      failures=0;
    }catch{
      if(!stopped && ++failures===3){
        text("header strong","Offline · last values");
        el("header span").style.color="var(--muted)";
        notify(null);
      }
    }finally{
      clearTimeout(timeout);
      if(!stopped)timer=setTimeout(poll,document.hidden?5000:1000);
    }
  }
  poll();
  return ()=>{stopped=true;clearTimeout(timer);controller?.abort();root.replaceChildren()};
}

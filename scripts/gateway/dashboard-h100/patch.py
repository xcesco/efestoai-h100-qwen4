from pathlib import Path
import shutil,sys
here=Path(__file__).resolve().parent
def frontend(root):
    folder=Path(root)/'src/components'
    ui=folder/'SiliconView.svelte'
    s=ui.read_text()
    shutil.copyfile(here/'EfestoLive.js',folder/'EfestoLive.js')
    if 'EfestoLive.js' in s:return
    def once(old,new):
        nonlocal s
        if s.count(old)!=1:raise SystemExit('Versione SiliconView non riconosciuta. Blocco: '+old[:60])
        s=s.replace(old,new)
    once('  const node = $derived(store.selectedNode);','''  import { mountLive } from "./EfestoLive.js";
  let monitor = $state<HTMLDivElement>();
  let ef = $state.raw<any>(null);
  const node = $derived(store.selectedNode);
  $effect(() => {
    const target = monitor;
    if (!target) { ef=null; return; }
    return mountLive(target, (data: any) => { ef=data; });
  });
  const enforcement = $derived(ef?.enforcedW ?? null);''')
    a=s.index('    <!-- Live Inference Throughput')
    b=s.index('    <!-- Interactive Data-Driven',a)
    s=s[:a]+'''    {#if node.id === "h100-nvl"}
      <div bind:this={monitor}></div>
    {:else}
'''+s[a:b]+'''    {/if}
'''+s[b:]
    once('    return latestGen ? 1 : 0;','    return ef?.batch ?? 0;')
    once('    if (!latestGen || latestGen.decodeTokPerS <= 0) return 0;', '    if (node?.id === "h100-nvl") return ef?.tps ?? 0;\n    if (!latestGen || latestGen.decodeTokPerS <= 0) return 0;')
    once('    const limit = frame?.gpu.power_limit_w || 0;', '    const limit = enforcement ?? frame?.gpu.power_limit_w ?? 0;')
    once('      powerLimitW: frame?.gpu.power_limit_w ?? null,','      powerLimitW: enforcement ?? frame?.gpu.power_limit_w ?? null,')
    once('{frame?.gpu.power_limit_w ? `Cap ${frame.gpu.power_limit_w.toFixed(0)} W` : "Dynamic TDP"}','{enforcement ? `Enforced ${enforcement.toFixed(0)} W` : frame?.gpu.power_limit_w ? `NVML setting ${frame.gpu.power_limit_w.toFixed(0)} W` : "Limit unavailable"}')
    once('${powerRegime.tokPerW > 0 ? ` · ${powerRegime.tokPerW.toFixed(2)} tok/W` : ""}', '')
    once('{powerRegime.label}', '{frame?.gpu.throttle_reasons?.includes("SwPowerCap") ? "Power limit" : powerRegime.label}')
    once('{powerRegime.detail}', '{frame?.gpu.throttle_reasons?.includes("SwPowerCap") ? "Clock constrained by the power limit" : powerRegime.detail}')
    once('Prefill {ev.prefillMs.toFixed(1)} ms · {Math.round(ev.prefillTokPerS).toLocaleString()} tok/s · TTFT', 'TTFT')
    once(' · {topo.peak_bandwidth_gbps.toFixed(0)} GB/s peak','{#if node.id !== "h100-nvl"} · {topo.peak_bandwidth_gbps.toFixed(0)} GB/s peak{/if}')
    once('{memCtrlSummary.hardwareRef}', '{node.id === "h100-nvl" ? "Controller activity" : memCtrlSummary.hardwareRef}')
    once('Streaming L2 pool (SHM drop box idle)','L2 counters unavailable')
    once('{formatMiB(l2TotalBytes)} free','{formatMiB(l2TotalBytes)} total')
    anchor='  const frame = $derived(node?.latest ?? null);'
    once(anchor,anchor+'''
  // Host data only. The store replaces latest with a new frame on each event.
  let hostFrame = $state.raw<typeof frame>(null);
  const hostClock = { key: "", at: -Infinity };
  $effect(() => {
    const current = frame;
    const key = node?.id ?? "";
    const now = performance.now();
    if (key !== hostClock.key || !current || now - hostClock.at >= 2000) {
      hostClock.key = key;
      hostClock.at = current ? now : -Infinity;
      hostFrame = current;
    }
  });
  const hostWorker = $derived(hostFrame?.gpu.processes[0] ?? null);''')
    for prefix in ['topHotCpuCores(', 'const cores = ']:
        old=prefix+'frame?.cpu.per_core_util_pct'
        once(old,old.replace('frame?', 'hostFrame?'))
    a=s.index('<!-- Host CPU & Interconnect -->')
    b=s.index('<!-- Active GPU Compute Processes -->',a)
    card=s[a:b].replace('frame','hostFrame').replace('primaryGpuProc','hostWorker')
    s=s[:a]+card+s[b:]
    once('class={styles.hotCoresRow}', 'class={styles.hotCoresRow} style="display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,10rem),1fr));font-variant-numeric:tabular-nums"')
    once('class={`mono ${styles.hotCorePill}`}', 'class={`mono ${styles.hotCorePill}`} style="white-space:nowrap;justify-content:center;min-width:0"')
    once('title={`Worker ${hostWorker.name}', 'style="grid-column:1/-1;justify-self:start;max-width:100%;overflow:hidden;white-space:nowrap;text-overflow:ellipsis" title={`Worker ${hostWorker.name}')
    ui.write_text(s)

def plan(root):
    root=Path(root)
    src=Path('engine.sh').read_text()
    compose=Path('compose.yaml').read_text()
    if 'EfestoAI timing feed' in src or '  telemetry:' in compose:raise SystemExit('Aggiornamento già installato o servizio telemetry presente.')
    if '--timings' not in compose or '<<: *base' not in compose or './build/web/dist:/web:ro' not in compose:raise SystemExit('Compose diverso dalla versione unified prevista.')
    start='    if [[ $line == '
    if src.count(start)!=1 or 'local line n=0' not in src:raise SystemExit('engine.sh non riconosciuto')
    src=src.replace('local line n=0','local line n=0 steps_count=0').replace(start,(here/'steps.inc').read_text()+start)
    (root/'engine.sh').write_text(src)
    (root/'compose.yaml').write_text(compose.rstrip()+'\n'+(here/'service.yaml').read_text())
    patch=Path('patch-ui.py').read_text()
    (root/'patch-ui.py').write_text(patch+'''
import runpy
runpy.run_path(str(Path(__file__).resolve().parent/'dashboard-h100'/'patch.py'))['frontend'](sys.argv[1])
''')
if __name__=='__main__':
    if sys.argv[1]=='plan':plan(sys.argv[2])
    else:frontend(sys.argv[2])

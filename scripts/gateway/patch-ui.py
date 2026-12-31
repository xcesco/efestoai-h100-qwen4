from pathlib import Path
import re,sys
# Modifica soltanto la copia destinata a Vite.
root=Path(sys.argv[1])/'src'
for p in root.rglob('*'):
    if p.suffix not in ('.ts','.js','.svelte'):continue
    s=p.read_text()
    s=re.sub(r"""(["'`])/(api|ws)(?=/)""",r"\1/ui/\2",s)
    s=s.replace('${window.location.host}/ws/live','${window.location.host}/ui/ws/live')
    p.write_text(s)
s=(root/'lib/store.svelte.ts').read_text()
if '/ui/ws/live' not in s or '/ui/api/nodes' not in s:
    sys.exit('Percorsi frontend cambiati, verificare store.svelte.ts')

import runpy
runpy.run_path(str(Path(__file__).resolve().parent/'dashboard-h100'/'patch.py'))['frontend'](sys.argv[1])

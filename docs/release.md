# Release — efestoai-h100-qwen4

Checklist completa per una release (la prima è `1.0.0`). Regola padre:
**i pin si muovono insieme e ogni re-pin vive nello stesso
commit** del file che cambia.

## 0. Gate di base

- `make test-ci` verde (pins, bash -n, shellcheck, py_compile, pytest
  tests/bench, compose config, github-workflow).
- `make test-installer` verde (36 check, no GPU).
- Issue della milestone in `ai:verified`; note di rilascio in
  `reports/releases/release-notes-X.Y.Z.md` (numero + link GitHub +
  esito verificato per issue).

## 1. Build dell'immagine

```bash
make doctor        # piattaforma
make build         # verify-pins + docker build (TARGET_CPU=x86-64-v3 default)
```

- Verificare nei log: patch 0001/0002 applicate, `cargo --locked` ok,
  `grep '/ui/assets/'` nella stage web ok, `ldd` del binario engine ok
  (libcublas.so.13 + libcudart.so.13).
- Annotare: digest locale, dimensione compressa, dimensione estratta
  (`docker image inspect` / `docker history`).

## 2. Push su Docker Hub + digest remoto

```bash
docker login -u xcesco --password-stdin <<< "$DOCKER_HUB_PAT"   # PAT solo in chat
docker tag  xcesco/efestoai-h100-qwen4:runtime xcesco/efestoai-h100-qwen4:1.0.0
docker push xcesco/efestoai-h100-qwen4:1.0.0
# latest solo se autorizzato:
#   docker tag xcesco/efestoai-h100-qwen4:1.0.0 xcesco/efestoai-h100-qwen4:latest
#   docker push xcesco/efestoai-h100-qwen4:latest
docker manifest inspect xcesco/efestoai-h100-qwen4:1.0.0   # digest remoto
```

Il digest autoritativo è quello **remoto** (`docker manifest inspect`,
index sha256) — non il locale.

Descrizione della pagina Hub (inglese): sorgente in
`reports/releases/dockerhub-description-X.Y.Z.md`, pubblicata con
`PATCH https://hub.docker.com/v2/repositories/xcesco/efestoai-h100-qwen4/`
(auth: `POST /v2/users/login/` con username+PAT → JWT, poi header
`Authorization: JWT <token>`; Basic/PAT diretto viene rifiutato in
scrittura). Vincoli: campo breve `description` max **100 byte**,
`full_description` è il markdown della Overview. Verificare con la GET
di rilettura e con la pagina renderizzata.

## 3. Re-pin del manifest (stesso commit)

In `install-manifest.json`:

- `image_digest` ← `sha256:<remoto>` (sostituisce `PIN-IMAGE-DIGEST`).
- `disk.image_compressed_gib` / `image_extracted_gib` / `min_free_gib`
  ← misure dello step 1 (sostituiscono i `PIN-*`).
- `slots_memory_gib.values` ← misure slots 1/2/4/8 (misura ridotta-capacity
  se la finestra VRAM non permette il full preset; annotare il metodo).

Poi, **nello stesso commit**:

```bash
NEW=$(sha256sum install-manifest.json | awk '{print $1}')
sed -i "s/^MANIFEST_SHA256=\"[^\"]*\"/MANIFEST_SHA256=\"$NEW\"/" install.sh
./scripts/verify-pins.sh          # deve essere 9 ok, 0 fail
```

(`verify-pins` senza `--remote` qui; con `--remote` dopo il push.)

## 4. Test di installazione su directory pulita

Sull'host H100 (preferibilmente `/data-raid0`):

```bash
rm -rf /data-raid0/tmp/release-test && mkdir -p /data-raid0/tmp/release-test
cd /data-raid0/tmp/release-test
curl -fsSL https://raw.githubusercontent.com/xcesco/efestoai-h100-qwen4/master/install.sh | bash
# attese: download 78,7 GB (resume+sha), pull per digest, healthy, smoke
```

Poi: `--update` (idempotente, chiave preservata), `--configure` (cambia
porta/slots), `--rotate-token`, rollback di un update fallito (backup
restore). Tutti i test senza regressione vs baseline.

## 5. Benchmark

```bash
CONCURRENCY=1,2,4,8 REPLICATES=3 make benchmark RUN_ID=release-1.0.0
make benchmark-status RUN_ID=release-1.0.0
```

- Raw in `benchmarks/results/release-1.0.0/` (commitpati).
- Nessuna regressione vs baseline (run di riferimento 2026-12-31:
  C1 662,9 / C2 1.044,4 / C4 1.472,6 tok/s —
  [benchmark-history](benchmark-history.it.md)).
- Cold-load time misurato → stringere `EFESTOAI_HEALTH_START_PERIOD` se
  il margine di 900s è troppo generoso (ri-pin manifest se cambia).

## 6. Tag + GitHub release

```bash
git tag -a 1.0.0 -m "EfestoAI H100 Qwen4 1.0.0"   # solo su richiesta esplicita
git push origin master 1.0.0
# gh CLI (se installato):
gh release create 1.0.0 --notes-file reports/releases/release-notes-1.0.0.md \
    --title "1.0.0"
# senza gh — API REST con il PAT (body bilingue in
# reports/releases/github-release-body-1.0.0.md):
BODY="$(python3 -c 'import json,sys; print(json.dumps({"tag_name":"1.0.0","name":"1.0.0","body":open("reports/releases/github-release-body-1.0.0.md").read(),"target_commitish":"master"}))')"
curl -fsS -X POST -H "Authorization: Bearer $GIT_PAT" \
     -H "Content-Type: application/json" -d "$BODY" \
     https://api.github.com/repos/xcesco/efestoai-h100-qwen4/releases
```

La release GitHub linka: tag+digest immagine, URL HF+revisione, comando
di installazione, note. `latest` solo se autorizzato.

## 7. Pulizia

- Rimuovere il tag probe Docker Hub (`probe-write-test`) e i token
  temporanei (`/tmp/opencode/{git-token,docker-token,git-creds}` —
  l'utente li ruota).
- Riavvio dello stack unificato se la finestra di test l'aveva toccato.
- Riportare lo stato finale (§19 del brief): versione, revisione
  Perence, URL Docker Hub, tag+digest, dimensioni immagine, URL HF +
  revisione, URL GitHub release, comando di installazione, config
  default, test, benchmark vs baseline, limitazioni, stato del servizio
  originale, file+commit modificati.

## Re-pin futuri (release X.Y.Z)

Stessa checklist; in più: bump gitlink submodule (se motore aggiornato)
+ `ARG PERENCE_REF` + campo `engine` del manifest — tutto nello stesso
commit; `SCRIPT_VERSION` in install.sh; `reports/releases/` con le note;
`benchmark-history` aggiornato (IT + EN insieme).

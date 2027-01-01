<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/efestoai-logo-dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="docs/assets/efestoai-logo.png" />
    <img src="docs/assets/efestoai-logo.png" alt="EfestoAI logo" width="224" height="224" />
  </picture>
</p>

# EfestoAI — H100 Qwen4

<p align="center">
  <a href="README.md">English</a> · <b>Italiano</b>
</p>

Ho creato **EfestoAI** per rendere semplice l'esecuzione di
**Qwen4-35B-A3B H8 FP8** su **NVIDIA H100** (NVL, SXM o PCIe). Con un solo
comando puoi scaricare il checkpoint e avviare il servizio in Docker,
senza compilare il motore.

Il progetto si basa su [Perence](https://github.com/PcificLtd/perence), il
motore di inferenza che esegue Qwen4 con **speculative decoding DFlash2
integrato**. EfestoAI prepara la configurazione, genera la chiave API e
verifica che il servizio risponda. L'API OpenAI-compat supporta immagini,
chiamate a strumenti, streaming e reasoning, con fino a 1.048.576 token di
contesto KV condiviso (262.144 token per sessione con i 4 slot predefiniti).

Questa è una distribuzione **H100-only**: linux/amd64 e Hopper `sm_90a`
esclusivamente. L'installer rifiuta qualsiasi altro host.

[Installazione rapida](#installazione-rapida) · [API e OpenCode](#api-e-opencode) ·
[Compilazione](#compilazione) ·
[Release 1.1.0](https://github.com/xcesco/efestoai-h100-qwen4/releases/tag/1.1.0)

## Prestazioni su H100

Il motore upstream pubblica **591,4 token/s** scrivendo una singola
risposta su una H100 SXM 80 GB e **5.271,7 token/s su 64 richieste**, con
READY in **1,364 s** con il modello preparato in memoria host
([risultati Perence](https://github.com/PcificLtd/perence)).

Campagna di distribuzione **`release-1.0.0`** (protocollo Jetson AI Lab
congelato, 3 repliche × 50 richieste, 0 errori) sul nodo di riferimento
(1x H100 NVL 96 GB, driver 580.178.04), configurazione servita: 4 slot,
pool KV condiviso da 1.048.576 token, KV FP8, DFlash2 auto:

| Token/s in output (mediana) | C1 | C2 | C4 | C8 |
|---|---:|---:|---:|---:|
| SPEED-Bench · summarization | 679,8 | 964,4 | 1.336,3 | 1.360,0 |
| SPEED-Bench · writing | 574,0 | 827,4 | 1.144,0 | 1.161,2 |
| Prompt di throughput | 406,6 | 405,6 | 567,8 | 521,4 |

- TTFT p50: **29–41 ms** a C1–C4 (SPEED-Bench); a C8 il pool a 4 slot
  si mette in coda (661–909 ms) — **C4 è il punto di saturazione**, C8
  aggiunge attesa, non throughput.
- Accettazione DFlash2 (fase misurata): **75–76%** summarization,
  **66–68%** writing/throughput.
- Contesto lungo (C1, output 64 token): **584 tok/s @32k**, 486–492
  @131k, 419–432 @255k; TTFT 19–43 ms.

<details>
<summary>Come abbiamo misurato le prestazioni</summary>

Protocollo congelato (metodologia NVIDIA genai-benchmarking): carichi
SPEED-Bench + throughput + contesto lungo con checksum congelati, seed
42, temperature 0, conteggi token da `usage`, warmup escluso, mediane
di 3 repliche. Risultati grezzi:
[`benchmarks/results/release-1.0.0/`](benchmarks/results/release-1.0.0/).
Il run di riferimento 2026-12-31 sullo stack unificato (C1 662,9 /
C2 1.044,4 / C4 1.472,6 tok/s totali, accettazione 72–73%) resta in
[Storia benchmark](docs/benchmark-history.it.md) — la campagna lo
pareggia o lo supera per carico di lavoro.

[Protocollo](benchmarks/protocol/README.md) · [Carichi di lavoro](benchmarks/workloads/README.md) ·
[Storia benchmark](docs/benchmark-history.it.md)

</details>

## Disco e memoria

Riserva **circa 84 GiB di spazio libero** per l'installazione (73,32 GiB
di pesi più margine; l'installer lo verifica). I pesi dei modelli sono
scaricati separatamente dall'immagine Docker e montati in sola lettura.

| Risorsa | Occupazione |
|---|---:|
| [Immagine Docker](install-manifest.json) | 0,64 GiB compressa / 0,91 GiB estratta (1.1.0, layer singolo; fissata nel manifest) |
| [Pesi dei modelli su disco](install-manifest.json) | 73,32 GiB |
| Memoria GPU riservata (4 slot, KV condiviso 1M, FP8) | **47 GiB** (pesi 36,03 + KV 10,33 + indice 0,63) |
| RAM host | **48 GiB minimo** — la tabella PLE n-gram (38,15 GiB) risiede in RAM host (mmap), non viene copiata in VRAM |

47 GiB entrano su H100 NVL 96 GB e SXM/PCIe 80 GB. Ogni slot permette una
sessione simultanea; il pool KV è condiviso, quindi con tutti gli slot
occupati ogni sessione dispone di 262.144 token di contesto.

## Installazione rapida

### Prerequisiti

- Una **NVIDIA H100** (NVL 96 GB, SXM 80 GB o PCIe 80 GB) con driver
  **R580 o successivo** (CUDA 13), su **Linux x86_64**.
- **Docker Engine** in esecuzione e accessibile dal tuo utente, con
  **Docker Compose v2**.
- **NVIDIA Container Toolkit** con il runtime `nvidia` registrato in
  Docker.
- **Circa 84 GiB di spazio libero** e **48 GiB di RAM**.
- Accesso a GitHub, Docker Hub e Hugging Face per scaricare installer,
  immagine e modelli.

<details>
<summary>Verifica Docker e il runtime NVIDIA prima di installare</summary>

Esegui questi comandi sull'host H100 con lo stesso utente che lancerà
l'installer.

```bash
docker compose version
docker info --format '{{range $name, $_ := .Runtimes}}{{println $name}}{{end}}'
```

Il primo comando deve mostrare la versione di Compose. Nell'elenco del
secondo deve comparire `nvidia`. Se manca, configura NVIDIA Container
Toolkit per Docker prima di procedere.

Lo [script](install.sh) usa anche `curl`, `openssl`, `sha256sum`, `awk`,
`sed`, `grep` e almeno uno tra `jq` e Python 3. Nessun compilatore, nessun
PyTorch, nessuna CLI Hugging Face: l'immagine è scaricata per digest e i
pesi sono scaricati con curl semplice.

</details>

### Avvio

**Accesso di rete.** La stabile 1.1.0 usa HTTP di default per le nuove
installazioni, con TLS persistente opzionale (certificato self-signed con
SAN oppure il tuo certificato/key PEM). Le installazioni migrate dalla
1.0.1 tengono HTTPS. HTTP non cifra token e prompt: usalo solo su rete
fidata e isolata, oppure scegli HTTPS. Per l'uso locale imposta il bind
a `127.0.0.1`.

```bash
curl -fsSL https://raw.githubusercontent.com/xcesco/efestoai-h100-qwen4/master/install.sh | bash
```

L'installer propone di creare `efestoai-h100-qwen4` nella cartella
corrente, genera la chiave API (mostrata una volta), scarica l'immagine e
il checkpoint pinnati (78.730.118.632 byte, verificati sha256), avvia il
container e attende che il motore sia healthy (il caricamento a freddo
richiede qualche minuto la prima volta).

**Entra nella cartella di installazione** per i comandi successivi. Se hai
cambiato porta, usa quella scelta al posto di `8000` in tutti gli esempi.

```bash
docker compose ps
curl -kfS https://127.0.0.1:8000/health
```

Controlla che il container sia `healthy` e che `/health` risponda. Se
l'avvio fallisce, esegui `docker compose logs --tail 50`.

<details>
<summary>Impostazioni predefinite</summary>

| Impostazione installer | Default |
|---|---|
| Container / progetto Compose | `efestoai-qwen4` |
| Bind / porta | `0.0.0.0:8000` (TLS) |
| Alias modello | `qwen4` |
| Sessioni simultanee (slot) | 4 |
| Capacità KV condivisa | 1.048.576 token (262.144 per slot) |
| KV cache | FP8 (E4M3) |
| Modello principale | Qwen4-35B-A3B **H8 FP8** |
| Drafter | **DFlash2** (integrato nel checkpoint, auto) |
| Visione | abilitata |
| Reasoning | abilitato (`enable_thinking`) |

[Guida alla configurazione](docs/config.md) · [Formato checkpoint](docs/checkpoint-h8.md)

</details>

## API e OpenCode

L'installer mostra la chiave generata una volta. Per rivederla, esegui
`cat secrets/api-key`. Tienila privata. Per testare le API sull'host,
carica la chiave nella shell corrente senza stamparla.

```bash
export EFESTOAI_API_KEY="$(cat secrets/api-key)"
```

Gli esempi usano l'alias predefinito `qwen4` e il certificato self-signed
(`-k`). Da un altro computer della LAN, sostituisci `127.0.0.1` con
l'indirizzo dell'host.

### OpenAI-compatible Chat Completions

```bash
curl -kfS https://127.0.0.1:8000/v1/chat/completions \
  -H "Authorization: Bearer $EFESTOAI_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{"model":"qwen4","messages":[{"role":"user","content":"Say hello."}],"max_tokens":128}'
```

Streaming, conteggio token, tool calling, input immagini (parti
`image_url`) e reasoning (`enable_thinking`) sono serviti dallo stesso
endpoint — vedi [scripts/test-api.sh](scripts/test-api.sh),
[scripts/test-multimodal.sh](scripts/test-multimodal.sh) e
[scripts/test-agentic.sh](scripts/test-agentic.sh) per esempi testati.

### OpenCode

```json
{
  "provider": {
    "my-h100": {
      "npm": "@ai-sdk/openai-compatible",
      "options": {
        "baseURL": "https://127.0.0.1:8000/v1",
        "apiKey": "{env:EFESTOAI_API_KEY}"
      },
      "models": { "qwen4": { "name": "qwen4" } }
    }
  }
}
```

**Anthropic Messages** (`/v1/messages`) non è fornito dal motore —
risponde 404 (documentato). Claude Code richiede quindi un proxy di
traduzione; qualsiasi client OpenAI (OpenCode, curl, SDK) funziona
direttamente. Anche `/v1/completions` e `/v1/responses` sono 404.

## Console web

Apri la console all'indirizzo `https://127.0.0.1:8000/ui/` (accetta
l'avviso del certificato self-signed) per monitorare throughput, memoria,
cache hit e uso del contesto per sessione. Il pannello EfestoAI live mostra
telemetria GPU e motore.

L'endpoint di salute `https://127.0.0.1:8000/health` è non autenticato
(liveness probe).

## Aggiornamenti e configurazione

Dalla cartella di installazione, esegui il comando che ti serve.

```bash
# Aggiornamento alla stable più recente (mantiene chiave + pesi)
curl -fsSL https://raw.githubusercontent.com/xcesco/efestoai-h100-qwen4/master/install.sh | bash -s -- --dir "$PWD" --update

# Cambio porta, slot, capacità o dtype KV
curl -fsSL https://raw.githubusercontent.com/xcesco/efestoai-h100-qwen4/master/install.sh | bash -s -- --dir "$PWD" --configure

# Rotazione della chiave API
curl -fsSL https://raw.githubusercontent.com/xcesco/efestoai-h100-qwen4/master/install.sh | bash -s -- --dir "$PWD" --rotate-token
```

Gli aggiornamenti mantengono la chiave API e riutilizzano i file dei
modelli invariati (cache sha256 + resume). La reinstallazione è
idempotente; un aggiornamento fallito ripristina la configurazione
precedente. `--check` reporta lo stato installato; `--dry-run` stampa il
piano senza toccare nulla.

## HTTP e HTTPS

Questi comandi richiedono un'immagine transport-capable
(`gateway_transport_version=1`): dalla 1.1.0. La 1.0.1 legacy tiene
HTTPS con il compose legacy fissato; la prima migrazione ricrea il
container una volta (chiave API e pesi conservati).

Dalla cartella di installazione, scarica l'installer:

```bash
curl -fsSL https://raw.githubusercontent.com/xcesco/efestoai-h100-qwen4/master/install.sh -o install.sh

# Prima migrazione da 1.0.1: conserva chiave e pesi, ricrea il container una volta
bash install.sh --dir "$PWD" --update --http

# Successivi cambi di protocollo: ricaricano solo nginx
bash install.sh --dir "$PWD" --reconfigure --http
bash install.sh --dir "$PWD" --reconfigure --https --tls-hostname h100.example.org

# Certificato e chiave propri (PEM, chiave non cifrata)
bash install.sh --dir "$PWD" --reconfigure --https --tls-cert /path/fullchain.pem --tls-key /path/privkey.pem
```

Per una nuova installazione compatibile, non serve specificare `--http`;
aggiungi `--https` se desideri TLS. Un update senza flag mantiene il
protocollo precedente. Il certificato self-signed include SAN e rimane
in `secrets/tls/server.crt`; importa il certificato nel trust store del
client e usa un nome presente nei SAN. La chiave privata rimane in
`secrets/tls/server.key`, non va distribuita. In caso di errore di
ricarica o verifica, l'installer ripristina la configurazione precedente.

Per HTTP, usa `http://h100.example.org:8000/v1` in OpenCode e
`http://h100.example.org:8000/ui/` nel browser. Per Claude Code resta
necessario un proxy di traduzione Anthropic/OpenAI. Vedi
[configurazione](docs/config.md) per il reverse proxy TLS.

## Compilazione

Per lavorare sul motore servono anche Git e Make. Il branch `master` può
contenere modifiche successive alla release stabile.

```bash
git clone --recurse-submodules https://github.com/xcesco/efestoai-h100-qwen4.git
cd efestoai-h100-qwen4
cp .env.example .env
chmod 600 .env
make doctor
make build
make models
make models-check
make up
make logs
```

Genera una chiave con `openssl rand -hex 32` in `secrets/api-key` (0600)
prima di `make up`. La build sorgente usa la porta e il bind da `.env`
(default `0.0.0.0:8000`).

Usa `make down` per fermare il servizio e `make help` per elencare i test
(`make test-ci` esegue il gate statico completo senza GPU).

<details>
<summary>Opzioni di build</summary>

L'immagine è costruita in tre stage (builder CUDA devel con toolchain Rust
pinnato, builder web Node, runtime CUDA) — ogni stage pinnato a
linux/amd64, base image con digest pinnati, motore costruito con
`cargo --release --locked --features hopper`. `TARGET_CPU` default
`x86-64-v3` (portabile tra server x86_64); `native` strappa di più dallo
Xeon di riferimento a costo di portabilità — vedi la misura A/B in
[docs/build-from-source.md](docs/build-from-source.md). cuBLAS resta
collegato dinamicamente (base runtime CUDA 13.0.2); il layout statico+nvprune
Thor/sm110 è irrilevante su Hopper e non è adottato.

[Architettura](docs/architecture.md) · [Pin](scripts/verify-pins.sh) ·
[Dockerfile](Dockerfile)

</details>

## Modelli

- [EfestoAI/Qwen4-35B-A3B-H8-FP8-DFlash2](https://huggingface.co/EfestoAI/Qwen4-35B-A3B-H8-FP8-DFlash2)
  — checkpoint H8 FP8 con drafter DFlash2 integrato (81/81 tensor
  byte-identici alla pubblicazione DFlash2 upstream).
- Tokenizer: `tiktoken.model` + `tokenizer_config.json` da
  [Qwen/Qwen4-35B-A3B](https://huggingface.co/Qwen/Qwen4-35B-A3B),
  revisione pinnata.

I file dei modelli sono scaricati separatamente dall'immagine Docker (mai
incorporati). Revisione pinnata, dimensioni per file e sha256 sono in
[install-manifest.json](install-manifest.json); i dettagli del formato sono
in [docs/checkpoint-h8.md](docs/checkpoint-h8.md).

## Documentazione

- [Note di rilascio](reports/releases/) · [Guida alla release](docs/release.md)
- [Architettura](docs/architecture.md) · [Configurazione](docs/config.md) ·
  [Compilazione](docs/build-from-source.md) ·
  [Checkpoint H8](docs/checkpoint-h8.md)
- [Installer](install.sh) · [Immagine Docker](https://hub.docker.com/r/xcesco/efestoai-h100-qwen4/tags)
- [Storia benchmark](docs/benchmark-history.it.md) ·
  [Protocollo benchmark](benchmarks/protocol/README.md)

<details>
<summary>Regole operative e GitHub workflow</summary>

- [AGENTS.md](AGENTS.md) — regole operative ·
  [GitHub agentic workflow](docs/github-workflow.md) ·
  [English documentation](README.md) ·
  [Note di pubblicazione Hugging Face](docs/huggingface-publication.md)

</details>

## Licenza e ringraziamenti

La distribuzione (script, compose, installer, docs) è
[Apache-2.0](LICENSE). Il [sottosmodulo Perence](upstream/perence) è
[MIT](https://github.com/PcificLtd/perence) (c) Pcific Marketplaces Ltd.
Il checkpoint deriva da Qwen4-35B-A3B e dal drafter DFlash2
(Apache-2.0); i checkpoint sono soggetti alle proprie licenze
Hugging Face. Le modifiche al motore specifiche H100 sono mantenute come
patch minime in [patches/h100-nvl](patches/h100-nvl).

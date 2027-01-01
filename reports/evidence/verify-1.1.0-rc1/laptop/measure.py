#!/usr/bin/env python3
"""measure.py — C1 TTFT/throughput sample against the gateway (SSE stream).

Usage: measure.py <base-url> <api-key-file> [runs]
Metrics per run: first SSE byte, first content delta (TTFT), total, content
deltas/s. Reasoning deltas are counted separately (Qwen4 is a reasoning
model). Median of N runs is printed. No deps beyond stdlib.
"""
import json
import ssl
import statistics
import sys
import time
import urllib.request

BASE = sys.argv[1].rstrip("/")
KEY = open(sys.argv[2]).read().strip()
RUNS = int(sys.argv[3]) if len(sys.argv) > 3 else 3
PROMPT = "Count from 1 to 60, one number per line."

ctx = ssl.create_default_context()
ctx.check_hostname = False
ctx.verify_mode = ssl.CERT_NONE

def one_run():
    body = json.dumps({
        "model": "qwen4",
        "messages": [{"role": "user", "content": PROMPT}],
        "stream": True,
        "max_tokens": 512,
    }).encode()
    req = urllib.request.Request(
        BASE + "/v1/chat/completions", data=body,
        headers={"Authorization": "Bearer " + KEY, "Content-Type": "application/json"})
    t0 = time.perf_counter()
    first_byte = first_content = None
    n_content = n_reasoning = 0
    with urllib.request.urlopen(req, context=ctx, timeout=120) as r:
        for raw in r:
            if not raw.startswith(b"data: ") or raw[6:10] == b"[DON":
                continue
            now = time.perf_counter()
            if first_byte is None:
                first_byte = now - t0
            try:
                chunk = json.loads(raw[6:])
            except json.JSONDecodeError:
                continue
            delta = (chunk.get("choices") or [{}])[0].get("delta") or {}
            if delta.get("content"):
                n_content += 1
                if first_content is None:
                    first_content = now - t0
            elif delta.get("reasoning_content"):
                n_reasoning += 1
    total = time.perf_counter() - t0
    return first_byte, first_content, total, n_content, n_reasoning

rows = [one_run() for _ in range(RUNS)]
print(json.dumps({"runs": [
    {"first_byte_s": round(a, 4), "ttft_content_s": round(b, 4),
     "total_s": round(c, 3), "content_deltas": d, "reasoning_deltas": e}
    for a, b, c, d, e in rows]}))
print("median:", json.dumps({
    "first_byte_s": round(statistics.median(a for a, *_ in rows), 4),
    "ttft_content_s": round(statistics.median(b for _, b, *_ in rows), 4),
    "total_s": round(statistics.median(c for _, _, c, *_ in rows), 3),
    "content_deltas": statistics.median(d for *_, d, _ in rows),
    "content_tok_s": round(statistics.median(d / c for _, _, c, d, _ in rows), 1)}))

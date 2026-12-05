"""Compare Cohere variants on the same clips: RAM, video memory, speed, text.

    python lean_bench.py <samples dir> <out.json> <backend> <threads> VARIANT...

VARIANT is label=model.gguf[,ENV=1,...]. Each variant runs in its own process. The first variant
is the baseline the others' text is compared with.
"""
from __future__ import annotations

import difflib
import json
import os
import subprocess
import sys
import time
import wave
from pathlib import Path

CLIPS = [("fleurs-en.wav", "en"), ("jfk.wav", "en"), ("product-names.wav", "en"), ("whole-earth.wav", "en"),
         ("love-loss.wav", "en"), ("death.wav", "en"), ("ar-short.wav", "ar"), ("ar-long.wav", "ar")]
MAX_S = 30
REPEATS = int(os.environ.get("BENCH_REPEATS", "2"))
CLIPS = CLIPS[:int(os.environ.get("BENCH_CLIPS", str(len(CLIPS))))]


def pcm16k(path):
    import numpy as np
    with wave.open(str(path), "rb") as h:
        assert h.getsampwidth() == 2 and h.getframerate() == 16000, path
        a = np.frombuffer(h.readframes(h.getnframes()), dtype="<i2").astype(np.float32) / 32768.0
        if h.getnchannels() > 1:
            a = a.reshape(-1, h.getnchannels()).mean(axis=1)
    return a[:16000 * MAX_S]


def private_mb(p):
    info = p.memory_info()
    return round((getattr(info, "private", None) or p.memory_full_info().uss) / 2**20)


def peak_private_mb(p):
    info = p.memory_info()
    peak = getattr(info, "peak_pagefile", None)   # Windows: peak committed private bytes
    return round(peak / 2**20) if peak else None


def gpu_used_mb():
    """Video memory in use on the whole GPU (Windows reports no per-process figure)."""
    try:
        out = subprocess.run(["nvidia-smi", "--query-gpu=memory.used", "--format=csv,noheader,nounits"],
                             capture_output=True, text=True, timeout=10).stdout.split()
        return int(out[0]) if out else None
    except (OSError, subprocess.TimeoutExpired, ValueError):
        return None


def worker(samples, backend, threads, model_path):
    import psutil
    import transcribe_cpp
    p = psutil.Process()
    out = {"private_before": private_mb(p)}
    gpu0 = gpu_used_mb()
    t = time.perf_counter()
    model = transcribe_cpp.Model(model_path, backend=backend)
    out["load_s"] = round(time.perf_counter() - t, 2)
    out["private_loaded"] = private_mb(p)
    out["rss_loaded"] = round(p.memory_info().rss / 2**20)
    gpu1 = gpu_used_mb()
    out["vram_loaded"] = gpu1 - gpu0 if gpu0 is not None and gpu1 is not None else None
    session = model.session(n_threads=threads)
    audio = {name: pcm16k(Path(samples) / name) for name, _ in CLIPS}
    session.run(audio[CLIPS[0][0]], language=CLIPS[0][1])   # warm-up, not timed
    clips, uss_max = {}, 0
    for name, lang in CLIPS:
        best, text = None, ""
        for _ in range(REPEATS):
            t = time.perf_counter()
            text = session.run(audio[name], language=lang).text
            took = time.perf_counter() - t
            best = took if best is None else min(best, took)
        print(f"clip {name}: {best:.2f} s", file=sys.stderr, flush=True)
        clips[name] = {"audio_s": round(len(audio[name]) / 16000, 2), "s": round(best, 3), "text": text.strip()}
        uss_max = max(uss_max, private_mb(p))
    out["private_running_max"] = uss_max
    out["private_peak"] = peak_private_mb(p)
    gpu2 = gpu_used_mb()
    out["vram"] = gpu2 - gpu0 if gpu0 is not None and gpu2 is not None else None
    out["rss_end"] = round(p.memory_info().rss / 2**20)
    out["clips"] = clips
    print("RESULT " + json.dumps(out), flush=True)


def words_kept(ref, hyp):
    a, b = ref.lower().split(), hyp.lower().split()
    if not a:
        return 1.0
    return sum(m.size for m in difflib.SequenceMatcher(None, a, b, autojunk=False).get_matching_blocks()) / len(a)


def main():
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    samples, out_path, backend, threads, *variants = sys.argv[1:]
    results = {}
    for spec in variants:
        label, rest = spec.split("=", 1)
        model, *envs = rest.split(",")
        env = dict(os.environ)
        env.update(e.split("=", 1) for e in envs)
        try:
            proc = subprocess.run([sys.executable, "-I", __file__, "--worker", samples, backend, threads, model],
                                  capture_output=True, text=True, env=env, encoding="utf-8", errors="replace",
                                  timeout=float(os.environ.get("BENCH_TIMEOUT_S", "3600")))
        except subprocess.TimeoutExpired as error:
            err = error.stderr.decode("utf-8", "replace") if isinstance(error.stderr, bytes) else (error.stderr or "")
            print(f"{label}: TIMED OUT", *(l for l in err.splitlines() if l.startswith("clip ")), sep="\n  ", flush=True)
            results[label] = {"failed": "timeout"}
            continue
        line = next((l for l in proc.stdout.splitlines() if l.startswith("RESULT ")), None)
        notes = [l for l in (proc.stderr or "").splitlines() if l.startswith("clip ") or "CPU_REPACK" in l or "promoted" in l
                 or "memory-mapped" in l or "copied" in l or ("weights" in l and "MiB" in l) or "loaded CPU backend" in l]
        if line is None:
            print(f"{label}: FAILED\n{proc.stderr[-3000:]}")
            results[label] = {"failed": proc.stderr[-3000:]}
            continue
        results[label] = json.loads(line[7:]) | {"env": envs, "model": model, "notes": notes}
        print(f"{label}: done", *notes, sep="\n  ", flush=True)
    Path(out_path).write_text(json.dumps(results, indent=1, ensure_ascii=False), encoding="utf-8")

    base = next((r for r in results.values() if "clips" in r), None)
    if base is None:
        return
    audio = sum(c["audio_s"] for c in base["clips"].values())
    print(f"\n{backend} x{threads} threads, {len(CLIPS)} clips, {audio:.0f} s of audio, best of {REPEATS}")
    print(f"{'variant':<14}{'RAM loaded':>11}{'RAM peak':>10}{'VRAM':>7}{'time s':>8}{'x real':>8}{'same text':>11}{'words kept':>12}")
    for label, r in results.items():
        if "failed" in r:
            print(f"{label:<14} FAILED")
            continue
        took = sum(c["s"] for c in r["clips"].values())
        same = sum(r["clips"][n]["text"] == base["clips"][n]["text"] for n in r["clips"])
        kept = min(words_kept(base["clips"][n]["text"], r["clips"][n]["text"]) for n in r["clips"])
        print(f"{label:<14}{r['private_loaded']:>8} MB{(r['private_peak'] or r['private_running_max']):>7} MB"
              f"{(str(r['vram']) + ' MB') if r['vram'] else '-':>8}{took:>8.2f}{took / audio:>8.3f}"
              f"{f'{same}/{len(CLIPS)}':>11}{kept:>11.0%}")


if __name__ == "__main__":
    if len(sys.argv) > 1 and sys.argv[1] == "--worker":
        worker(sys.argv[2], sys.argv[3], int(sys.argv[4]), sys.argv[5])
    else:
        main()

"""A made-up Scribe library in the files layout 0.5 used, and a check that 0.8 moved every call.
   old_library.py make <data dir>   |   old_library.py check <data dir>"""
import json, sqlite3, sys
from pathlib import Path

N = 60
def sid(i): return f"202611{1 + i % 28:02d}T{8 + i % 10:02d}{i % 60:02d}00Z_{i:012x}"
def wj(p, o): p.parent.mkdir(parents=True, exist_ok=True); p.write_text(json.dumps(o, ensure_ascii=False), encoding="utf-8")
def line(i, k): return f"Call {i} line {k}: the price is {i * 10 + k} dollars." if k % 2 else f"مكالمة {i} سطر {k}: السعر {i * 10 + k} دولار."

def make(root):
    wj(root / "config" / "policies.json", {"projects": {"alpha": {"name": "Alpha", "mode": "standard"}}})
    for i in range(N):
        s, m, art = sid(i), root / "meetings" / sid(i), f"call-{i:03d}"
        wj(m / "manifest.json", {"session_id": s, "title": f"Made-up call {i}", "project": "alpha" if i % 3 == 0 else None,
            "started_at": f"2026-11-{1 + i % 28:02d}T{8 + i % 10:02d}:{i % 60:02d}:00Z", "duration_ms": 60000, "lifecycle": "completed",
            "artifact_folder": art, "canonical_transcript": "transcripts/live.jsonl"})
        rows = [{"segment_id": f"s{k}", "start_ms": k * 2000, "end_ms": k * 2000 + 1500, "channel": "mic" if k % 2 else "system",
                 "speaker_id": "local_user" if k % 2 else "spk_1", "text": line(i, k)} for k in range(20)]
        (m / "transcripts").mkdir(parents=True, exist_ok=True)
        (m / "transcripts" / "live.jsonl").write_text("\n".join(json.dumps(r, ensure_ascii=False) for r in rows) + "\n", encoding="utf-8")
        wj(m / "outputs" / "notes.json", {"notes": {"en": {"summary": [f"Decided price {i}"]}, "ar": {"summary": [f"قرار السعر {i}"]}}})
        wj(m / "outputs" / "plan.json", {"phases": [{"tasks": [{"id": "t1", "text_en": f"Send offer {i}", "owner": "Mona", "done": i % 2 == 0}]}]})
        wj(root / "artifacts" / art / "tasks.json", {})
    broken = root / "meetings" / "20261130T090000Z_ffffffffffff"   # a call whose file was cut off must not stop the move
    broken.mkdir(parents=True); (broken / "manifest.json").write_text('{"session_id": "2026', encoding="utf-8")
    print(f"made {N} calls and one broken one in {root}")

def check(root):
    db = sqlite3.connect(f"file:{(root / 'scribe.db').as_posix()}?mode=ro", uri=True); bad = []
    meta = dict(db.execute("select key, value from schema_meta"))
    if not meta.get("v4_verified_at"): bad.append("the new storage was not marked as checked")
    calls = {r[0]: r[1] for r in db.execute("select call_id, title from calls")}
    for i in range(N):
        s = sid(i)
        if s not in calls: bad.append(f"call {i} is missing"); continue
        texts = [r[0] for r in db.execute("select text from segments where call_id=? order by start_ms", (s,))]
        if texts != [line(i, k) for k in range(20)]: bad.append(f"call {i}: {len(texts)} of 20 lines, or changed words")
        if not any(f"Decided price {i}" in str(r) for r in db.execute("select * from call_notes where call_id=?", (s,))): bad.append(f"call {i}: notes missing")
        if not any(f"Send offer {i}" in str(r) for r in db.execute("select * from tasks where call_id=?", (s,))): bad.append(f"call {i}: task missing")
    everywhere = {p.parent.name for p in root.rglob("manifest.json")}
    lost = [sid(i) for i in range(N) if sid(i) not in everywhere]
    if lost: bad.append(f"original files gone for {len(lost)} calls")
    if "20261130T090000Z_ffffffffffff" not in everywhere: bad.append("the broken call's folder was removed")
    print(f"{len(calls)} calls in the new storage; quick_check: {db.execute('pragma quick_check').fetchone()[0]}")
    print("PASS: every call, line, note and task is there" if not bad else "FAIL\n" + "\n".join(bad[:20]))
    return 1 if bad else 0

if __name__ == "__main__":
    root = Path(sys.argv[2]).resolve()
    sys.exit(make(root) if sys.argv[1] == "make" else check(root))

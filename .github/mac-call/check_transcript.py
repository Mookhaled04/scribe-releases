"""Word error rate of the test call's transcript against the spoken script.
    python check_transcript.py <script.txt> <transcript file> [max_wer]"""
import re, sys
from pathlib import Path

STAMP = re.compile(r"\s*\[(\d+):(\d+)(?::(\d+))?\]")


def in_time_order(text):
    """Transcript lines sorted by their [mm:ss] stamp (the file groups them by speaker)."""
    stamped = []
    for line in text.splitlines():
        m = STAMP.match(line)
        if not m:
            continue
        parts = [int(x) for x in m.groups() if x is not None]
        seconds = parts[0] * 60 + parts[1] if len(parts) == 2 else parts[0] * 3600 + parts[1] * 60 + parts[2]
        stamped.append((seconds, line))
    if not stamped:
        return text
    stamped.sort(key=lambda item: item[0])
    return "\n".join(line for _, line in stamped)


def words(text):
    text = in_time_order(text)
    text = re.sub(r"\bmac\s+os\b", "macos", text, flags=re.I)
    text = re.sub(r"^#.*$", "", text, flags=re.M)               # header lines
    text = re.sub(r"\[[^\]]*\]", " ", text)                      # [00:01] or [speaker] tags
    text = re.sub(r"^\s*[\w ]{1,30}:\s", " ", text, flags=re.M)  # "Speaker 1:" prefixes
    return re.findall(r"[a-z0-9']+", text.lower())


def wer(ref, hyp):
    d = list(range(len(hyp) + 1))
    for i, r in enumerate(ref, 1):
        prev, d[0] = d[0], i
        for j, h in enumerate(hyp, 1):
            prev, d[j] = d[j], min(d[j] + 1, d[j - 1] + 1, prev + (r != h))
    return d[-1] / max(1, len(ref))


ref = words(Path(sys.argv[1]).read_text(encoding="utf-8"))
hyp = words(Path(sys.argv[2]).read_text(encoding="utf-8", errors="replace"))
limit = float(sys.argv[3]) if len(sys.argv) > 3 else 1.0
score = wer(ref, hyp)
print(f"script words: {len(ref)}  transcript words: {len(hyp)}  WER: {score:.1%}  (limit {limit:.0%})")
sys.exit(0 if score <= limit else 1)

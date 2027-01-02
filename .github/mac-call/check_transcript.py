"""Word error rate of the test call's transcript against the spoken script.
    python check_transcript.py <script.txt> <transcript file> [max_wer]
    python check_transcript.py sides <folder with script*.txt> <transcript file> [max]

"sides" is for the call played through the virtual microphone and the speakers. There "your" voice is
played by an app, and a Mac's call audio is everything its apps play, so the other side's track rightly
holds your lines too and one score for the whole text only counted those twice. Each side is checked on
its own: every word that side said has to be in its lines (lost), and nothing nobody said may be (made up).

Two copies of your line that fall together are an echo to Scribe, and it keeps the speakers' one (coverage.json counts them as
"bleed"). Then your words are looked for in both sides' lines. The caller has checked that mic.wav has a voice in it."""
import json, re, sys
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


def common(a, b):
    """How many words of a are in b, in order."""
    row = [0] * (len(b) + 1)
    for x in a:
        prev = 0
        for j, y in enumerate(b, 1):
            prev, row[j] = row[j], (prev + 1 if x == y else max(row[j], row[j - 1]))
    return row[-1]


def echoes(transcript):
    """How many lines from your microphone Scribe dropped as an echo of the speakers."""
    try:
        return json.loads((transcript.parent / "coverage.json").read_text(encoding="utf-8"))["categories"]["bleed"]["rows"]
    except (OSError, KeyError, ValueError):
        return 0


def sides(folder, transcript, limit):
    text = transcript.read_text(encoding="utf-8", errors="replace")
    everything, ok = words((folder / "script.txt").read_text(encoding="utf-8")), True
    for label, name in (("You", "script-you.txt"), ("Call", "script-call.txt")):
        said = words((folder / name).read_text(encoding="utf-8"))
        in_lines = "You|Call" if label == "You" and echoes(transcript) else label
        heard = words("\n".join(l for l in text.splitlines() if re.match(rf"\s*\[[^\]]*\]\s*(\*\*)?\s*(?:{in_lines}):", l)))
        lost, made_up = len(said) - common(said, heard), 0 if "|" in in_lines else len(heard) - common(heard, everything)
        score = (lost + made_up) / max(1, len(said))
        ok = ok and score <= limit
        print(f"{label}{' (an echo of yours was dropped)' if '|' in in_lines else ''}: said {len(said)} words, lost {lost}, made up {made_up}: {score:.1%}  (limit {limit:.0%})")
    return ok


if sys.argv[1] == "sides":
    sys.exit(0 if sides(Path(sys.argv[2]), Path(sys.argv[3]), float(sys.argv[4]) if len(sys.argv) > 4 else 0.25) else 1)

ref = words(Path(sys.argv[1]).read_text(encoding="utf-8"))
hyp = words(Path(sys.argv[2]).read_text(encoding="utf-8", errors="replace"))
limit = float(sys.argv[3]) if len(sys.argv) > 3 else 1.0
score = wer(ref, hyp)
print(f"script words: {len(ref)}  transcript words: {len(hyp)}  WER: {score:.1%}  (limit {limit:.0%})")
sys.exit(0 if score <= limit else 1)

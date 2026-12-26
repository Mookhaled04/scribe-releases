"""Build a two-person test call for the recorder's replay mode: system.wav is the other side,
mic.wav is you. Each line is spoken by macOS `say` and placed on its speaker's track with the
other track silent, like a real call. Writes script.txt (the words, in order) for the checker.
    python make_call.py <out_dir>"""
import json, subprocess, sys, tempfile
from pathlib import Path
import numpy as np
import soundfile as sf

RATE = 48_000
LINES = [  # (track, voice, text): the other side on system, you on mic
    ("system", "Samantha", "Hi, thanks for joining. Can we review the launch plan for the Mac app today?"),
    ("mic", "Daniel", "Sure. The build works on the new macOS and the installer opens the app."),
    ("system", "Samantha", "Great. What is left before we send it to the first tester?"),
    ("mic", "Daniel", "We need to test call audio on a real Mac and decide on signing with Apple."),
    ("system", "Samantha", "Okay. Please send the test build to Sara by Monday and I will review the notes on Tuesday."),
    ("mic", "Daniel", "Agreed. I will also check that the overlay stays hidden during screen sharing."),
]

def voice_ok(name):
    out = subprocess.run(["say", "-v", "?"], capture_output=True, text=True).stdout
    return any(line.split()[0] == name for line in out.splitlines() if line.strip())

def main(out):
    out.mkdir(parents=True, exist_ok=True)
    tracks = {"system": [], "mic": []}
    gap = np.zeros(int(0.8 * RATE), np.float32)
    with tempfile.TemporaryDirectory() as tmp:
        for i, (track, voice, text) in enumerate(LINES):
            wav = Path(tmp) / f"{i}.wav"
            cmd = ["say", "-o", str(wav), "--file-format=WAVE", f"--data-format=LEF32@{RATE}"]
            if voice_ok(voice):
                cmd[1:1] = ["-v", voice]
            subprocess.run(cmd + [text], check=True)
            audio, rate = sf.read(wav, dtype="float32")
            assert rate == RATE, rate
            other = "mic" if track == "system" else "system"
            tracks[track] += [audio, gap]
            tracks[other] += [np.zeros(len(audio), np.float32), gap]
    lead = np.zeros(2 * RATE, np.float32)  # two quiet seconds before the first word
    for name, parts in tracks.items():
        sf.write(out / f"{name}.wav", np.concatenate([lead, *parts, np.zeros(3 * RATE, np.float32)]), RATE)
    (out / "script.txt").write_text("\n".join(t for _, _, t in LINES) + "\n", encoding="utf-8")
    # each side's own words, for the call that is really recorded (check_transcript.py sides)
    for side, name in (("mic", "script-you.txt"), ("system", "script-call.txt")):
        (out / name).write_text("\n".join(t for s, _, t in LINES if s == side) + "\n", encoding="utf-8")
    seconds = len(sf.read(out / "system.wav")[0]) / RATE
    print(json.dumps({"seconds": round(seconds, 1), "lines": len(LINES)}))

if __name__ == "__main__":
    main(Path(sys.argv[1]))

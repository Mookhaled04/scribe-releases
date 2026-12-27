import json, sys, wave
import numpy as np
P = sys.argv[1]
def env(x, r):
    w = r // 20; n = len(x) // w
    return np.sqrt((x[:n * w].reshape(n, w) ** 2).mean(1))
f = wave.open(P + '/ref.wav'); R = f.getframerate()
ref = env(np.frombuffer(f.readframes(f.getnframes()), np.int16).astype(np.float32).reshape(-1, f.getnchannels()).mean(1) / 32768, R)
def place(got, part):   # where a part of the speech is in the recording, to 50 ms
    return int(np.argmax(np.correlate(np.minimum(got, .2), np.minimum(part, .2), 'valid'))) / 20
for v, name in [('a', 'released'), ('b', 'released'), ('c', 'last fix'), ('d', 'last fix'), ('m', 'NEW'), ('n', 'NEW')]:
    try:
        raw = open(f'{P}/{v}.raw', 'rb').read(); at = raw.index(b'\n'); h = json.loads(raw[:at]); c = h['channels']; body = raw[at + 1:]
        got = env(np.frombuffer(body[:len(body) // (4 * c) * 4 * c], np.float32).reshape(-1, c).max(1), h['rate'])
        x = np.correlate(np.minimum(got, .2), np.minimum(ref, .2), 'valid'); k = int(np.argmax(x)); g = got[k:k + len(ref)]; on = ref > .02; lost = on & (g < .0005)
        half = len(ref) // 2; tail = len(ref) - 300
        drift = (place(got[max(0, k + tail - 60):], ref[tail:]) + max(0, k + tail - 60) / 20) - (place(got[:k + 340], ref[:300])) - tail / 20
        print(f"{name} {h}: recorded {len(got)/20:.1f} s, speech {on.sum()/20:.1f} s, lost {lost.sum()/20:.2f} s, end against start moved {drift:+.2f} s, each 5 s:", [round(float(lost[i:i+100].sum()/20), 1) for i in range(0, len(lost), 100)])
    except Exception as e: print(name, repr(e))

# holes: runs of exact zeros of 3 to 84 ms with sound on both sides (the 50 ms steps above cannot see them)
for v, name in [('a', 'released'), ('b', 'released'), ('c', 'last fix'), ('d', 'last fix'), ('m', 'NEW'), ('n', 'NEW')]:
    raw = open(f'{P}/{v}.raw', 'rb').read(); at = raw.index(b'\n'); h = json.loads(raw[:at]); c = h['channels']; body = raw[at + 1:]
    x = np.abs(np.frombuffer(body[:len(body) // (4 * c) * 4 * c], np.float32).reshape(-1, c)).max(1)
    d = np.diff(np.concatenate([[0], (x == 0).astype(np.int8), [0]])); a, b = np.flatnonzero(d == 1), np.flatnonzero(d == -1); ms = (b - a) / h['rate'] * 1000
    k = (ms > 3) & (ms < 84) & (a > 0) & (b < len(x)); print(f"HOLES {name}: {k.sum()}, {ms[k].sum() / 1000:.2f} s, from {a[k][:1] / h['rate']} to {a[k][-1:] / h['rate']}")

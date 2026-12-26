import json, sys, wave
import numpy as np
P = sys.argv[1]
def env(x, r):
    w = r // 20; n = len(x) // w
    return np.sqrt((x[:n * w].reshape(n, w) ** 2).mean(1))
f = wave.open(P + '/ref.wav'); R = f.getframerate()
ref = env(np.frombuffer(f.readframes(f.getnframes()), np.int16).astype(np.float32).reshape(-1, f.getnchannels()).mean(1) / 32768, R)
for v in 'adeghijk':
    try:
        raw = open(f'{P}/{v}.raw', 'rb').read(); at = raw.index(b'\n'); h = json.loads(raw[:at]); c = h['channels']; body = raw[at + 1:]
        got = env(np.frombuffer(body[:len(body) // (4 * c) * 4 * c], np.float32).reshape(-1, c).max(1), h['rate'])
        x = np.correlate(np.minimum(got, .2), np.minimum(ref, .2), 'valid'); k = int(np.argmax(x)); g = got[k:k + len(ref)]; on = ref > .02; lost = on & (g < .0005)
        print(f"{v} {h}: speech {on.sum()/20:.1f} s, lost {lost.sum()/20:.2f} s, each 5 s:", [round(float(lost[i:i+100].sum()/20), 1) for i in range(0, len(lost), 100)])
    except Exception as e: print(v, repr(e))

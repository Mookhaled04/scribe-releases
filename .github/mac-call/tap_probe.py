import json, sys, wave
import numpy as np
P = sys.argv[1]
def env(x, r):
    w = r // 20; n = len(x) // w
    return np.sqrt((x[:n * w].reshape(n, w) ** 2).mean(1))
f = wave.open(P + '/ref.wav'); R = f.getframerate()
ref = env(np.frombuffer(f.readframes(f.getnframes()), np.int16).astype(np.float32).reshape(-1, f.getnchannels()).mean(1) / 32768, R)
def show(name, x, rate):
    got = env(x, rate)
    if len(got) < len(ref): print(name, 'too short', len(got) / 20); return
    c = np.correlate(np.minimum(got, .2), np.minimum(ref, .2), 'valid'); k = int(np.argmax(c)); g = got[k:k + len(ref)]; on = ref > .02
    print(f"{name}: speech {on.sum()/20:.1f} s, lost {(on & (g < .0005)).sum()/20:.2f} s, peak {np.abs(x).max():.2f}")
    print('  ref ' + ''.join('#' if x > .02 else '.' for x in ref[::3])); print('  got ' + ''.join('#' if x > .02 else '.' for x in g[::3]))
for n in [f'{k}-{w}' for w in ('sox', 'afplay', 'engine') for k in (1, 2, 3)]:
    try:
        f = wave.open(f'{P}/{n}-loop.wav'); show(n + ' SPEAKER', np.frombuffer(f.readframes(f.getnframes()), np.int16).astype(np.float32).reshape(-1, f.getnchannels()).max(1) / 32768, f.getframerate())
    except Exception as e: print(n, 'speaker', repr(e))
    if 'notap' in n: continue
    try:
        raw = open(f'{P}/{n}-tap.raw', 'rb').read(); at = raw.index(b'\n'); h = json.loads(raw[:at]); c = h['channels']; body = raw[at + 1:]
        show(f'{n} TAP {h}', np.frombuffer(body[:len(body) // (4 * c) * 4 * c], np.float32).reshape(-1, c).max(1), h['rate'])
    except Exception as e: print(n, 'tap', repr(e))

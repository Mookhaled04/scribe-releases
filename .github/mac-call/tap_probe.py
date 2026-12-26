import json, sys, wave
import numpy as np
P = sys.argv[1]
def env(x, r):
    w = r // 20; n = len(x) // w
    return np.sqrt((x[:n * w].reshape(n, w) ** 2).mean(1))
f = wave.open(P + '/ref.wav'); R = f.getframerate()
ref = env(np.frombuffer(f.readframes(f.getnframes()), np.int16).astype(np.float32).reshape(-1, f.getnchannels()).mean(1) / 32768, R)
for load in ('idle', 'busy'):
    for v in 'ab':
        try:
            raw = open(f'{P}/{v}-{load}.raw', 'rb').read(); at = raw.index(b'\n'); h = json.loads(raw[:at])
        except Exception as e:
            print(v, load, 'no audio', repr(e)); continue
        body = raw[at + 1:]; body = body[:len(body) // (4 * h['channels']) * 4 * h['channels']]
        got = env(np.frombuffer(body, np.float32).reshape(-1, h['channels']).mean(1), h['rate'])
        c = np.correlate(got, ref, 'valid') if len(got) >= len(ref) else [0]
        k = int(np.argmax(c)); g = got[k:k + len(ref)]; on = ref[:len(g)] > .02
        lost = on & (g < .0005)
        print(f"{v} {load}: header {h}, {len(got)/20:.1f} s, starts at {k/20:.1f} s, speech {on.sum()/20:.1f} s, lost {lost.sum()/20:.2f} s")
        print('  ref ' + ''.join('#' if x > .02 else '.' for x in ref[::4])); print('  got ' + ''.join('#' if x > .02 else '.' for x in g[::4]))

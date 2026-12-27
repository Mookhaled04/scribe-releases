"""Is Scribe's overlay kept out of a screen share? Compares three captures of the same screen:

  off   the overlay shown, Hide from share off   (it should be in the capture)
  on    the overlay shown, Hide from share on    (it should NOT be in the capture)
  gone  the overlay hidden (Cmd+Shift+H)         (what the screen looks like without it)

inside each Scribe window's rectangle (from `desk sharing Scribe`, taken in the "off" state).
Hidden works when "on" matches "gone" there, and the test is only meaningful when "off" does not
(the capture method can see the overlay at all). Run once per capture method.

  python share_check.py <method> <off.png> <on.png> <gone.png> <windows.txt> <display_width_points>
Exit 0: hidden works. 1: the overlay shows in a share. 2: inconclusive."""
import sys

import numpy as np
from PIL import Image


def load(path):
    return np.asarray(Image.open(path).convert("RGB"), dtype=np.float32)


def main(method, off_p, on_p, gone_p, windows_p, width_pts):
    off, on, gone = load(off_p), load(on_p), load(gone_p)
    scale = off.shape[1] / float(width_pts)
    rects = []
    for line in open(windows_p, encoding="utf-8"):
        parts = line.rstrip("\n").split("\t")
        if len(parts) < 3:
            continue
        x, y, w, h = (int(v) for v in parts[2].split())
        if w < 20 or h < 20:
            continue
        rects.append((parts[1], x, y, w, h, parts[3] if len(parts) > 3 else ""))
    if not rects:
        print(f"{method}: no Scribe window on screen to check")
        return 2
    verdicts = []
    for wid, x, y, w, h, share in rects:
        x0, y0 = max(0, int(x * scale)), max(0, int(y * scale))
        x1, y1 = min(off.shape[1], int((x + w) * scale)), min(off.shape[0], int((y + h) * scale))
        if x1 - x0 < 10 or y1 - y0 < 10:
            continue
        region = (slice(y0, y1), slice(x0, x1))
        seen_off = float(np.abs(off[region] - gone[region]).mean())   # overlay visible vs not there
        seen_on = float(np.abs(on[region] - gone[region]).mean())     # hidden vs not there
        if seen_off < 3:
            verdict = "inconclusive (the capture shows no difference even with Hide off)"
            verdicts.append(2)
        elif seen_on < max(1.5, seen_off * 0.1):
            verdict = "HIDDEN from the share"
            verdicts.append(0)
        else:
            verdict = "VISIBLE in the share"
            verdicts.append(1)
        print(f"{method}: window {wid} {w}x{h} at {x},{y} ({share}): with Hide off differs from "
              f"empty by {seen_off:.1f}, with Hide on by {seen_on:.1f} -> {verdict}")
    if not verdicts:
        return 2
    if 1 in verdicts:
        return 1
    return 0 if 0 in verdicts else 2


if __name__ == "__main__":
    sys.exit(main(*sys.argv[1:7]))

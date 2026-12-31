"""Add word timing to a Cohere Transcribe 2 .tstt file: the word-timestamp CTC head and the tables that turn the
decoder's tokens into the head's labels. The model's own tensors are copied unchanged.

  python tools/add_cohere_align.py model.tstt /path/to/cohere-nano out.tstt

Added tensors (v3 directory entries, 64-byte aligned blobs):
  ali.ctc.w   int8 per-channel [C, d_enc]  aux_ctc.heads.{L}.net.1.weight (a kernel-1 Conv1d)
  ali.ctc.b   f32 [C]
  ali.cfg     bytes: u32 version=1, layer L, classes C, blank, unk, n_chars, n_merges, V (decoder vocab),
              then i32 byte_id[256] (the head tokenizer's <0xNN> pieces)
  ali.norm    bytes: u32 off[V+1], then per decoder token its text as the head sees it (NFKC, casefold, without
              Unicode C/P/S/Z characters except "." and U+066B, which depend on the digits next to them)
  ali.chars   bytes: (u32 code point, i32 id) pairs of the head tokenizer's one-character pieces, by code point
  ali.merges  bytes: (i32 left, i32 right, i32 rank, i32 result) of its BPE merges, by (left, right)

The labels match the reference (CohereAsrV2Processor._map_to_ctc_labels) when each word is joined from its tokens'
texts, the dots kept only between digits, then BPE-encoded after a word-start marker, without the blank.
Needs numpy only.
"""
import argparse, json, os, struct, sys, unicodedata

import numpy as np

WS = "▁"
HDR = struct.Struct("<4sII16I")
ENT = struct.Struct("<64sII4IIIQQQQ")


def read_tensor(path, name):
    with open(path, "rb") as f:
        n = struct.unpack("<Q", f.read(8))[0]
        hdr = json.loads(f.read(n))
        info = hdr[name]
        s, e = info["data_offsets"]
        f.seek(8 + n + s)
        raw = f.read(e - s)
    if info["dtype"] == "BF16":
        u = np.frombuffer(raw, dtype="<u2").astype(np.uint32) << 16
        a = u.view(np.float32)
    elif info["dtype"] == "F32":
        a = np.frombuffer(raw, dtype="<f4")
    else:
        raise SystemExit(f"{name}: unsupported dtype {info['dtype']}")
    return a.reshape(info["shape"]).astype(np.float32)


def keep(ch):
    return ch in ".٫" or unicodedata.category(ch)[0] not in "CPSZ"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("model")
    ap.add_argument("hf_dir")
    ap.add_argument("out")
    a = ap.parse_args()

    cfg = json.load(open(os.path.join(a.hf_dir, "config.json"), encoding="utf-8"))
    ah = cfg["alignment_head_config"]
    layer, n_classes = int(ah["word_timestamp_layer"]), int(ah["vocab_size"])

    dec = json.load(open(os.path.join(a.hf_dir, "tokenizer.json"), encoding="utf-8"))
    dvocab = dec["model"]["vocab"]
    pieces = [None] * len(dvocab)
    for p, i in dvocab.items():
        pieces[i] = p
    for t in dec.get("added_tokens", []):
        if t["id"] < len(pieces):
            pieces[t["id"]] = t["content"]

    ali = json.load(open(os.path.join(a.hf_dir, "alignment_tokenizer", "tokenizer.json"), encoding="utf-8"))
    avocab = ali["model"]["vocab"]
    blank, unk = avocab[WS], avocab["<unk>"]
    if blank != n_classes - 1:
        raise SystemExit(f"blank {blank} is not the last of {n_classes} classes")
    byte_id = [avocab.get(f"<0x{b:02X}>", unk) for b in range(256)]
    chars = sorted((ord(p), i) for p, i in avocab.items() if len(p) == 1)
    merges = {}
    for r, m in enumerate(ali["model"]["merges"]):
        l, rr = m if isinstance(m, list) else m.split(" ")
        merges.setdefault((avocab[l], avocab[rr]), (r, avocab[l + rr]))
    merge_rows = sorted((l, r, rank, res) for (l, r), (rank, res) in merges.items())

    # the head's text of each decoder token (byte pieces and special tokens: empty; C reads tok.meta for those)
    texts = []
    for p in pieces:
        if p is None or (p.startswith("<") and p.endswith(">")):
            texts.append(b"")
            continue
        s = unicodedata.normalize("NFKC", p.replace(WS, " ")).casefold()
        texts.append("".join(c for c in s if keep(c)).encode("utf-8"))
    off = [0]
    for t in texts:
        off.append(off[-1] + len(t))
    norm = struct.pack(f"<{len(off)}I", *off) + b"".join(texts)

    w = read_tensor(os.path.join(a.hf_dir, "model.safetensors"), f"aux_ctc.heads.{layer}.net.1.weight")
    w = w.reshape(w.shape[0], -1)
    b = read_tensor(os.path.join(a.hf_dir, "model.safetensors"), f"aux_ctc.heads.{layer}.net.1.bias")
    s = np.abs(w).max(1, keepdims=True) / 127.0
    s[s == 0] = 1.0
    q = np.clip(np.round(w / s), -127, 127).astype(np.int8)

    cfgb = struct.pack("<8I", 1, layer, n_classes, blank, unk, len(chars), len(merge_rows), len(pieces))
    cfgb += struct.pack("<256i", *byte_id)
    chars_b = b"".join(struct.pack("<Ii", cp, i) for cp, i in chars)
    merges_b = b"".join(struct.pack("<4i", *r) for r in merge_rows)

    # --- read the model, append ---
    src = open(a.model, "rb").read()
    magic, ver, n, *hp = HDR.unpack_from(src, 0)
    if magic != b"TSTT" or ver != 3:
        raise SystemExit("not a .tstt v3 file")
    entries = []
    for k in range(n):
        e = list(ENT.unpack_from(src, HDR.size + 128 * k))
        name = e[0].rstrip(b"\0").decode()
        if name.startswith("ali."):
            raise SystemExit(f"{a.model} already has {name}")
        entries.append(e)
    old_base = (HDR.size + 128 * n + 63) & ~63
    blob_end = max(max(e[9] + e[10], (e[11] + e[12]) if e[12] else 0) for e in entries)

    new = []  # (name, dtype, shape, group, bytes1, bytes2)
    new.append(("ali.ctc.w", 1, q.shape, q.shape[1], q.tobytes(), s.astype("<f4").tobytes()))
    new.append(("ali.ctc.b", 0, b.shape, 0, b.astype("<f4").tobytes(), b""))
    for name, blob in (("ali.cfg", cfgb), ("ali.norm", norm), ("ali.chars", chars_b), ("ali.merges", merges_b)):
        new.append((name, 3, (len(blob),), 0, blob, b""))

    new_base = (HDR.size + 128 * (n + len(new)) + 63) & ~63
    delta = new_base - old_base
    out = bytearray(HDR.pack(b"TSTT", 3, n + len(new), *hp))
    for e in entries:
        e = list(e)
        e[9] += delta
        if e[12]:
            e[11] += delta
        out += ENT.pack(*e)
    tail = bytearray()
    pos = (blob_end - old_base + 63) & ~63  # relative to the new base, after the copied blobs
    new_entries = []
    for name, dt, shape, g, b1, b2 in new:
        sh = list(shape) + [1] * (4 - len(shape))
        o1 = pos; pos = (pos + len(b1) + 63) & ~63
        o2 = pos if b2 else 0
        if b2:
            pos = (pos + len(b2) + 63) & ~63
        new_entries.append(ENT.pack(name.encode(), dt, len(shape), *sh, g, 0, new_base + o1, len(b1),
                                    (new_base + o2) if b2 else 0, len(b2)))
        tail += b"\0" * (o1 - (blob_end - old_base + 63 & ~63) - len(tail)) + b1
        if b2:
            tail += b"\0" * (o2 - (blob_end - old_base + 63 & ~63) - len(tail)) + b2
    for e in new_entries:
        out += e
    out += b"\0" * (new_base - len(out))
    out += src[old_base:blob_end]
    out += b"\0" * (new_base + ((blob_end - old_base + 63) & ~63) - len(out))
    out += tail
    open(a.out, "wb").write(out)
    print(f"{a.out}: {n} + {len(new)} tensors, CTC head {q.shape[0]}x{q.shape[1]} from layer {layer}, "
          f"{len(chars)} chars, {len(merge_rows)} merges, {len(out) / 1e6:.1f} MB")


if __name__ == "__main__":
    main()

"""Write a copy of the Cohere GGUF whose 96 conformer pointwise conv kernels are 2-D Q8_0
matrices [d_model, out] instead of F16 [1, d_model, out]. Every other tensor and key is copied
byte for byte.

    python lean_gguf.py <in.gguf> <out.gguf>
"""
import sys

import numpy as np
from gguf import GGMLQuantizationType as Q, GGUFReader, GGUFValueType as V, GGUFWriter
from gguf.quants import quantize

src, dst = sys.argv[1], sys.argv[2]
r = GGUFReader(src)
arch = r.fields["general.architecture"].contents()
w = GGUFWriter(dst, arch, use_temp_file=False)
for name, field in r.fields.items():
    if name.startswith("GGUF.") or name == "general.architecture":
        continue
    vtype = field.types[0]
    sub = field.types[-1] if vtype == V.ARRAY else None
    w.add_key_value(name, field.contents(), vtype, sub_type=sub)

changed = 0
for t in r.tensors:
    is_pw = ".conv.pointwise" in t.name and t.name.endswith(".weight") and t.tensor_type == Q.F16
    if is_pw:
        ne = [int(x) for x in t.shape]          # ggml order: [1, d_model, out]
        assert ne[0] == 1 and ne[1] % 32 == 0, (t.name, ne)
        f32 = np.asarray(t.data, dtype=np.float32).reshape(ne[2], ne[1])
        w.add_tensor(t.name, quantize(f32, Q.Q8_0), raw_dtype=Q.Q8_0)
        changed += 1
    else:
        w.add_tensor(t.name, t.data, raw_dtype=t.tensor_type)

w.write_header_to_file()
w.write_kv_data_to_file()
w.write_tensors_to_file()
w.close()
print(f"{changed} pointwise kernels -> Q8_0, {len(r.tensors)} tensors written to {dst}")

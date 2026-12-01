#!/usr/bin/env python3
"""Convert AuraFace (glintr100.onnx, Apache-2.0) to a compact Core ML model.

    uv venv -p 3.12 venv
    uv pip install -p venv/bin/python 'torch==2.7.*' coremltools onnx onnx2torch onnxruntime 'numpy<2.3'
    venv/bin/python scripts/convert_model.py glintr100.onnx out/AuraFace.mlpackage

The input of the Core ML model is a 112x112 image; the [-1, 1] scaling is part
of the model. The output "embedding" has 512 floats and is not normalised.
"""
import hashlib
import sys

import coremltools as ct
import coremltools.optimize.coreml as cto
import numpy as np
import onnx
import onnxruntime as ort
import torch
from onnx2torch import convert
from PIL import Image

SHA256 = "a7933ea5330113b01c9b60351d8f4c33003f145d8470ac5f0e52ee2effe25c60"


def main(src, dst):
    with open(src, "rb") as f:
        digest = hashlib.sha256(f.read()).hexdigest()
    if digest != SHA256:
        sys.exit(f"unexpected model hash {digest}")

    proto = onnx.load(src)
    print("first ops:", [n.op_type for n in proto.graph.node[:6]])
    net = convert(proto).eval()
    traced = torch.jit.trace(net, torch.rand(1, 3, 112, 112))
    model = ct.convert(
        traced,
        inputs=[ct.ImageType(name="face", shape=(1, 3, 112, 112), scale=1 / 127.5,
                             bias=[-1, -1, -1], color_layout=ct.colorlayout.RGB)],
        outputs=[ct.TensorType(name="embedding")],
        minimum_deployment_target=ct.target.macOS14,
        compute_precision=ct.precision.FLOAT16,
    )
    model = cto.palettize_weights(model, cto.OptimizationConfig(
        global_config=cto.OpPalettizerConfig(mode="kmeans", nbits=8, weight_threshold=2048)))
    model.short_description = "AuraFace v1 face embedding (fal, Apache-2.0)"
    model.save(dst)

    # Parity check against the original network.
    session = ort.InferenceSession(src, providers=["CPUExecutionProvider"])
    rng = np.random.default_rng(0)
    worst = 1.0
    for _ in range(8):
        small = rng.integers(0, 255, (7, 7, 3), dtype=np.uint8)
        img = Image.fromarray(small).resize((112, 112), Image.BICUBIC)
        x = (np.asarray(img, np.float32).transpose(2, 0, 1)[None] / 127.5) - 1
        a = session.run(None, {session.get_inputs()[0].name: x})[0].ravel()
        b = model.predict({"face": img})["embedding"].ravel()
        worst = min(worst, float(a @ b / np.linalg.norm(a) / np.linalg.norm(b)))
    print(f"worst cosine vs ONNX: {worst:.5f}")
    if worst < 0.99:
        sys.exit("conversion is not accurate enough")


if __name__ == "__main__":
    main(*sys.argv[1:3])

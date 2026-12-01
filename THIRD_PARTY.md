# Third-party components

## AuraFace v1

Face embedding network `glintr100.onnx` by fal, <https://huggingface.co/fal/AuraFace-v1>,
revision `af6d057c9b0ec4071d4c49c80e3539258798b609`, Apache License 2.0
(`licenses/AuraFace-LICENSE.md`).

**Changed:** converted to Core ML with 8-bit palettised weights by
`scripts/convert_model.py`. Cosine similarity to the original output is at
least 0.999 on the script's random test images.

The app has no other third-party code.

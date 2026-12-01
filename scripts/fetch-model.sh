#!/bin/zsh
# Downloads the converted model (made with convert_model.py) and checks its hash.
set -euo pipefail
cd "$(dirname "$0")/.."
SHA=3f67345275010ecc254725bd7e87e51b216cb295c9c57ce8ec4103f000cf35e2
mkdir -p build
curl -fL --retry 3 -o build/AuraFace.zip \
  https://github.com/dr-apple/fakeid-for-mac/releases/download/model-v1/AuraFace.mlmodelc.zip
echo "$SHA  build/AuraFace.zip" | shasum -a 256 -c -
ditto -x -k build/AuraFace.zip build/
rm build/AuraFace.zip

#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C
name=YOLOv3Int8LUT.mlmodel
sha=0e32f297ad9cfc0ea8e67276867956488c7ee10dc87c057da4debc939e20b76d
check() { printf '%s  %s\n' "$sha" "$1" | shasum -a 256 -c -; }
mkdir -p Models
if [[ -f "Models/$name" ]]; then
  check "Models/$name"
elif [[ "${1:-}" == --check ]]; then
  echo "Missing $name. Run scripts/model.sh to download." >&2
  exit 1
else
  curl -fSL --proto '=https' --proto-redir '=https' --retry 2 --max-time 600 \
    "https://ml-assets.apple.com/coreml/models/Image/ObjectDetection/YOLOv3/$name" -o "Models/$name.partial"
  check "Models/$name.partial"
  mv "Models/$name.partial" "Models/$name"
fi

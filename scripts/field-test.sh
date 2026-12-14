#!/bin/bash
# Rebuild the public, local-only test clips and run ARC's real video pipeline.
set -euo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C
dir="$PWD/.build/validation"
mkdir -p "$dir"
ff="${FFMPEG:-ffmpeg}"
if ! command -v "$ff" >/dev/null; then
  echo "Set FFMPEG to an executable ffmpeg path." >&2
  exit 1
fi
fetch() {
  if [[ ! -e "$dir/$1" ]]; then
    curl -fsSL --proto '=https' --proto-redir '=https' --retry 2 "$2" -o "$dir/$1.partial"
    mv "$dir/$1.partial" "$dir/$1"
  fi
  printf '%s  %s\n' "$3" "$dir/$1" | shasum -a 256 -c -
}
fetch throw.webm 'https://upload.wikimedia.org/wikipedia/commons/5/53/20240301_Jackson_McAndrew_free_throw_video_01.webm' a3fe6000b8dcfe1a5dfbe2a90d497eb4503542f24e3df00327101e48c5ffc558
fetch shot.ogv 'https://upload.wikimedia.org/wikipedia/commons/2/2e/Basketball-Shot-Types-and-Shot-Success-in-Different-Levels-of-Competitive-Basketball-pone.0128885.s001.ogv' 5f73f1a5185144f0f88a8182180dc3830d9b9aa6f04115b3a3d0735adcacbf32
convert_clip() {
  "$ff" -y -v error -i "$dir/$1" -an -map_metadata -1 -vf "fps=30,$2" -c:v libx264 -crf "$3" -pix_fmt yuv420p "$dir/$4.mp4"
}
convert_clip throw.webm scale=720:960 15 court
convert_clip throw.webm crop=400:1220:470:136,scale=320:976 15 player
convert_clip shot.ogv crop=540:840:670:120 14 jump
cat > "$dir/court.json" <<'LABELS'
[{"file": "court.mp4", "view": "Front", "hand": "Right", "timesMS": {"Ball lift": 1100, "Release": 1700}, "absent": ["Takeoff", "Landing", "Jump apex"]}]
LABELS
cat > "$dir/jump.json" <<'LABELS'
[{"file":"jump.mp4","view":"Front","hand":"Right","timesMS":{"Ball lift":1733.333,"Release":2166.667,"Takeoff":2133.333,"Landing":2533.333},"absent":[]}]
LABELS
cat > "$dir/player.json" <<'LABELS'
[{"file": "player.mp4", "view": "Front", "hand": "Right", "timesMS": {"Ball lift": 1100, "Release": 1700}, "absent": ["Takeoff", "Landing", "Jump apex"]}]
LABELS
if [[ "${1:-}" == --prepare-only ]]; then exit 0; fi
scripts/model.sh --check
scripts/mac.sh test --build-only
for sample in court jump player; do
  echo "Testing $sample"
  .build/checks --benchmark "$dir/$sample.json" | tee "$dir/results-$sample.log"
  # One labeled attempt per manifest. Allow one frame for hand/landing
  # labels and three for the ankle-based takeoff estimate at 30 fps.
  awk -F, -v sample="$sample" '
    /^Clips: / {
      split($0, parts, " ")
      split(parts[6], counts, "/")
      complete = counts[1] > 0 && counts[1] == counts[2]
    }
    /^event,/ { header = 1; next }
    header {
      rows++
      limit = ($1 == "Takeoff" ? 100.01 : 33.34)
      if ($2 != $3 || $6 != 0 || ($3 > 0 && ($4 == "NA" || $4+0 > limit))) {
        print "FAIL", sample, $0 > "/dev/stderr"
        failed = 1
      }
    }
    END {
      if (!complete || rows != (sample == "jump" ? 4 : 5)) {
        print "FAIL", sample, "incomplete model coverage or label report" > "/dev/stderr"
        failed = 1
      }
      exit failed
    }
  ' "$dir/results-$sample.log"
  echo "PASS · $sample"
done

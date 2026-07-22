#!/usr/bin/env bash
set -euo pipefail

# AGC equivalence harness: old vendored MiniWebRTC legacy AGC vs the M149
# in-tree legacy AGC, driven by identical wrapper-faithful logic (driver.cc).
# Builds two host (macOS) binaries, runs both over a deterministic corpus,
# and diffs the outputs sample-by-sample.
#
# Env:
#   MINIWEBRTC_DIR  path to the app repo's MiniWebRTC/MiniWebRTC (old sources)
#   WEBRTC_SRC      path to a synced WebRTC checkout (new sources)
#   OUT             scratch dir (default: ./out under this dir)

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$HERE/../../.." && pwd)"

MINIWEBRTC_DIR="${MINIWEBRTC_DIR:-/Users/942v/Development/iOS/zello/zello-ios-client/MiniWebRTC/MiniWebRTC}"
WEBRTC_SRC="${WEBRTC_SRC:-$REPO_ROOT/.webrtc-build/src}"
OUT="${OUT:-$HERE/out}"

log() { printf '[agc-equivalence] %s\n' "$*"; }

[ -d "$MINIWEBRTC_DIR/modules" ] || { log "MINIWEBRTC_DIR wrong: $MINIWEBRTC_DIR"; exit 1; }
[ -d "$WEBRTC_SRC/modules" ] || { log "WEBRTC_SRC wrong: $WEBRTC_SRC"; exit 1; }

rm -rf "$OUT"
mkdir -p "$OUT/obj_old" "$OUT/obj_new" "$OUT/corpus" "$OUT/res_old" "$OUT/res_new"

CFLAGS="-O2 -DNDEBUG -DWEBRTC_POSIX -DWEBRTC_MAC"

# --- old binary: vendored MiniWebRTC sources ---------------------------------
log "building agc_old"
OLD_C_SOURCES=(
  "$MINIWEBRTC_DIR/modules/audio_processing/agc/legacy/analog_agc.c"
  "$MINIWEBRTC_DIR/modules/audio_processing/agc/legacy/digital_agc.c"
  "$MINIWEBRTC_DIR/common_audio/signal_processing/division_operations.c"
  "$MINIWEBRTC_DIR/common_audio/signal_processing/copy_set_operations.c"
  "$MINIWEBRTC_DIR/common_audio/signal_processing/spl_sqrt.c"
  "$MINIWEBRTC_DIR/common_audio/signal_processing/resample_by_2.c"
)
OLD_CC_SOURCES=(
  "$MINIWEBRTC_DIR/common_audio/signal_processing/dot_product_with_scale.cc"
  "$MINIWEBRTC_DIR/rtc_base/checks.cc"
)
old_objs=()
for f in "${OLD_C_SOURCES[@]}"; do
  o="$OUT/obj_old/$(basename "${f%.*}").o"
  clang $CFLAGS -I"$MINIWEBRTC_DIR" -c "$f" -o "$o"
  old_objs+=("$o")
done
for f in "${OLD_CC_SOURCES[@]}"; do
  o="$OUT/obj_old/$(basename "${f%.*}").o"
  clang++ $CFLAGS -std=c++14 -I"$MINIWEBRTC_DIR" -c "$f" -o "$o"
  old_objs+=("$o")
done
clang++ $CFLAGS -std=c++14 -I"$MINIWEBRTC_DIR" \
  "$HERE/driver.cc" "$HERE/impl_old.cc" "${old_objs[@]}" -o "$OUT/agc_old"

# --- new binary: M149 checkout sources ---------------------------------------
log "building agc_new"
NEW_C_SOURCES=(
  "$WEBRTC_SRC/common_audio/signal_processing/division_operations.c"
  "$WEBRTC_SRC/common_audio/signal_processing/copy_set_operations.c"
  "$WEBRTC_SRC/common_audio/signal_processing/spl_sqrt.c"
  "$WEBRTC_SRC/common_audio/signal_processing/resample_by_2.c"
  "$WEBRTC_SRC/common_audio/third_party/spl_sqrt_floor/spl_sqrt_floor.c"
)
NEW_CC_SOURCES=(
  "$WEBRTC_SRC/modules/audio_processing/agc/legacy/analog_agc.cc"
  "$WEBRTC_SRC/modules/audio_processing/agc/legacy/digital_agc.cc"
  "$WEBRTC_SRC/common_audio/signal_processing/dot_product_with_scale.cc"
  "$WEBRTC_SRC/rtc_base/checks.cc"
)
NEW_INC=(-I"$WEBRTC_SRC" -I"$WEBRTC_SRC/third_party/abseil-cpp")
new_objs=()
for f in "${NEW_C_SOURCES[@]}"; do
  o="$OUT/obj_new/$(basename "${f%.*}").o"
  clang $CFLAGS "${NEW_INC[@]}" -c "$f" -o "$o"
  new_objs+=("$o")
done
for f in "${NEW_CC_SOURCES[@]}"; do
  o="$OUT/obj_new/$(basename "${f%.*}").o"
  clang++ $CFLAGS -std=c++17 "${NEW_INC[@]}" -c "$f" -o "$o"
  new_objs+=("$o")
done
clang++ $CFLAGS -std=c++17 "${NEW_INC[@]}" \
  "$HERE/driver.cc" "$HERE/impl_new.cc" "${new_objs[@]}" -o "$OUT/agc_new"

# --- corpus + run -------------------------------------------------------------
log "generating corpus"
python3 "$HERE/gen_corpus.py" "$OUT/corpus"

TARGET_DB=2  # app passes -2.0; wrapper takes fabsf -> targetLevelDbfs 2

log "processing corpus"
for f in "$OUT/corpus/"*.s16le; do
  base="$(basename "$f")"
  rate="${base##*_}"; rate="${rate%.s16le}"
  "$OUT/agc_old" "$rate" "$TARGET_DB" "$f" "$OUT/res_old/$base"
  "$OUT/agc_new" "$rate" "$TARGET_DB" "$f" "$OUT/res_new/$base"
done

log "comparing"
python3 "$HERE/compare.py" "$OUT/res_old" "$OUT/res_new"

#!/usr/bin/env bash
set -euo pipefail

# Apply the Zello AGC export step to a WebRTC source checkout.
#
# Copies the WebRTCAGC ObjC++ wrapper (from patch/agc/RTCWebRTCAGC/) into the
# tree and wires it into the GN build so the class ships as a public header +
# exported symbol of WebRTC.framework.
#
# All edits are anchored and idempotent (guarded by ZELLO-AGC marker comments):
# running this script twice against the same tree is a no-op the second time.
# Called by scripts/build_webrtc_xcframework.sh (patch_agc) right after
# patch_ssl_roots.
#
# Usage: apply_agc.sh <webrtc-src-dir>

SRC="${1:?usage: apply_agc.sh <webrtc-src-dir>}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

log() { printf '[apply-agc] %s\n' "$*"; }

if [ ! -f "$SRC/sdk/BUILD.gn" ]; then
  log "error: $SRC does not look like a WebRTC checkout (no sdk/BUILD.gn)"
  exit 1
fi

# 1. Copy wrapper sources into the tree (overwrite = idempotent).
mkdir -p "$SRC/sdk/objc/api/agc"
cp "$SCRIPT_DIR/RTCWebRTCAGC/WebRTCAGC.h" "$SRC/sdk/objc/api/agc/WebRTCAGC.h"
cp "$SCRIPT_DIR/RTCWebRTCAGC/WebRTCAGC.mm" "$SRC/sdk/objc/api/agc/WebRTCAGC.mm"
log "copied WebRTCAGC.{h,mm} -> sdk/objc/api/agc/"

# 2. GN edits (anchored, idempotent). Fails loudly if an anchor is missing —
#    that means the milestone moved and the anchors below need re-verification.
python3 - "$SRC" <<'PYEOF'
import sys
from pathlib import Path

src = Path(sys.argv[1])

def edit(path, transform):
    p = src / path
    text = p.read_text()
    new = transform(text, str(path))
    if new != text:
        p.write_text(new)
        print(f"[apply-agc] patched {path}")
    else:
        print(f"[apply-agc] {path} already patched, skipping")

def insert_after_anchor(text, anchor, insertion, label, path, start=0):
    if insertion.strip() in text:
        return text
    idx = text.find(anchor, start)
    if idx == -1:
        sys.exit(f"[apply-agc] ERROR: anchor for {label} not found in {path}: {anchor!r}")
    end = idx + len(anchor)
    return text[:end] + insertion + text[end:]

# --- sdk/BUILD.gn -----------------------------------------------------------

def patch_sdk_build_gn(text, path):
    # a. New rtc_library target, appended at top level (file end), guarded by
    #    marker comments.
    if "ZELLO-AGC-BEGIN webrtc_agc_objc" not in text:
        text = text.rstrip("\n") + """

# ZELLO-AGC-BEGIN webrtc_agc_objc (added by patch/agc/apply_agc.sh)
if (is_ios) {
  rtc_library("webrtc_agc_objc") {
    visibility = [ "*" ]
    sources = [
      "objc/api/agc/WebRTCAGC.h",
      "objc/api/agc/WebRTCAGC.mm",
    ]
    deps = [ "../modules/audio_processing/agc:legacy_agc" ]
  }
}
# ZELLO-AGC-END webrtc_agc_objc
"""

    # b1. Public header: add to common_objc_headers. RTCAudioSource.h also
    #     appears in other targets' sources lists earlier in the file, so
    #     scope the anchor search to after the common_objc_headers opener.
    list_idx = text.find("common_objc_headers = [")
    if list_idx == -1:
        sys.exit(f"[apply-agc] ERROR: common_objc_headers list not found in {path}")
    text = insert_after_anchor(
        text,
        '"objc/api/peerconnection/RTCAudioSource.h",',
        '\n          "objc/api/agc/WebRTCAGC.h",  # ZELLO-AGC header',
        "public header list (common_objc_headers)",
        path,
        start=list_idx,
    )

    # b2. Framework deps: add :webrtc_agc_objc to the framework_objc bundle
    #     target, anchored on the target declaration + its deps list.
    marker = '":webrtc_agc_objc",  # ZELLO-AGC dep'
    if marker not in text:
        idx = text.find('("framework_objc")')
        if idx == -1:
            sys.exit(f"[apply-agc] ERROR: framework_objc target not found in {path}")
        deps_idx = text.find("deps = [", idx)
        if deps_idx == -1:
            sys.exit(f"[apply-agc] ERROR: deps list of framework_objc not found in {path}")
        end = deps_idx + len("deps = [")
        text = text[:end] + "\n      " + marker + text[end:]
    return text

edit("sdk/BUILD.gn", patch_sdk_build_gn)

# --- modules/audio_processing/agc/BUILD.gn ----------------------------------
# legacy_agc's visibility is restricted to modules/audio_processing; widen it
# so //sdk:webrtc_agc_objc may depend on it.

def patch_legacy_agc_visibility(text, path):
    marker = '"//sdk:*",  # ZELLO-AGC visibility'
    if marker in text:
        return text
    idx = text.find('rtc_library("legacy_agc")')
    if idx == -1:
        sys.exit(f"[apply-agc] ERROR: legacy_agc target not found in {path}")
    vis_idx = text.find("visibility = [", idx)
    if vis_idx == -1:
        sys.exit(f"[apply-agc] ERROR: visibility list of legacy_agc not found in {path}")
    end = vis_idx + len("visibility = [")
    return text[:end] + "\n    " + marker + text[end:]

edit("modules/audio_processing/agc/BUILD.gn", patch_legacy_agc_visibility)

print("[apply-agc] GN edits complete")
PYEOF

log "done"

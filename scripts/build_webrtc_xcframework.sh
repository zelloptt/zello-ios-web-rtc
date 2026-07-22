#!/usr/bin/env bash
set -euo pipefail

# Build a WebRTC iOS XCFramework from pinned Google source with an updated TLS
# root bundle (includes the ISRG roots used by Let's Encrypt), strip dSYMs, and
# zip it into Artifacts/WebRTC.zip for local SPM distribution.
#
# Version + build config come from webrtc.env (committed). Any variable can be
# overridden on the command line, e.g. `MILESTONE=7900 make buildfw`.
#
# Usage:
#   make buildfw
#   # or: bash scripts/build_webrtc_xcframework.sh
#
# Optional environment overrides (defaults in webrtc.env / below):
#   WORKDIR=<repo>/.webrtc-build           # Google source checkout (~6GB, gitignored)
#   KEEP_WORKDIR=0                         # 1 = keep checkout after success (faster rebuilds)
#   FETCH_TARGET=webrtc_ios
#   FETCH_ARGS="--nohooks --no-history"
#   OUTPUT_DIR=$WORKDIR/src/out_ios_libs   # must live under the source tree
#   RUN_GCLIENT_HOOKS=1
#   AUTO_COMMIT=1                          # 0 = don't git-commit Artifacts/WebRTC.zip
#   TAG=x.y.z                              # semver tag for the artifact commit (prompts if unset)

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# Load committed build config (version pin + arches). Existing environment wins.
if [ -f "$REPO_ROOT/webrtc.env" ]; then
  # shellcheck disable=SC1091
  . "$REPO_ROOT/webrtc.env"
fi

WORKDIR="${WORKDIR:-$REPO_ROOT/.webrtc-build}"
KEEP_WORKDIR="${KEEP_WORKDIR:-0}"
MILESTONE="${MILESTONE:-7827}"
BRANCH="branch-heads/${MILESTONE}"
FETCH_TARGET="${FETCH_TARGET:-webrtc_ios}"
FETCH_ARGS="${FETCH_ARGS:---nohooks --no-history}"
BUILD_CONFIG="${BUILD_CONFIG:-release}"
DEPLOYMENT_TARGET="${DEPLOYMENT_TARGET:-16.0}"
IOS_ARCHS="${IOS_ARCHS:-device:arm64 simulator:arm64 simulator:x64}"
ROOT_BUNDLE_URL="${ROOT_BUNDLE_URL:-https://curl.se/ca/cacert.pem}"
OUTPUT_DIR="${OUTPUT_DIR:-$WORKDIR/src/out_ios_libs}"
ARTIFACTS_DIR="$REPO_ROOT/Artifacts"
RUN_GCLIENT_HOOKS="${RUN_GCLIENT_HOOKS:-1}"
AUTO_COMMIT="${AUTO_COMMIT:-1}"

log() { printf '[build-webrtc-ios] %s\n' "$*"; }

# Retry a command up to SYNC_RETRIES times with SYNC_RETRY_DELAY seconds between
# attempts. googlesource.com rate-limits burst clones (HTTP 429); a plain retry
# after a pause typically clears it.
SYNC_RETRIES="${SYNC_RETRIES:-3}"
SYNC_RETRY_DELAY="${SYNC_RETRY_DELAY:-60}"

retry() {
  local attempt=1
  while true; do
    if "$@"; then
      return 0
    fi
    if [ "$attempt" -ge "$SYNC_RETRIES" ]; then
      log "command failed after $attempt attempts: $*"
      return 1
    fi
    log "attempt $attempt/$SYNC_RETRIES failed (likely rate limit); retrying in ${SYNC_RETRY_DELAY}s: $*"
    sleep "$SYNC_RETRY_DELAY"
    attempt=$((attempt + 1))
  done
}

require_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    log "missing required command: $1"
    exit 1
  fi
}

setup_workspace() {
  mkdir -p "$WORKDIR"
  cd "$WORKDIR"

  if [ ! -d depot_tools ]; then
    log "cloning depot_tools"
    git clone https://chromium.googlesource.com/chromium/tools/depot_tools.git
  fi
  export PATH="$WORKDIR/depot_tools:$PATH"

  if [ ! -d src ]; then
    log "fetching $FETCH_TARGET workspace (~6GB, one time)"
    # shellcheck disable=SC2086
    retry fetch $FETCH_ARGS "$FETCH_TARGET"
  fi
}

sync_sources() {
  export PATH="$WORKDIR/depot_tools:$PATH"
  cd "$WORKDIR/src"

  log "checking out $BRANCH"
  retry git fetch origin "refs/$BRANCH"
  git checkout -f -B "$BRANCH" FETCH_HEAD

  cd "$WORKDIR"
  log "running gclient sync"
  retry gclient sync --with_branch_heads

  if [ "$RUN_GCLIENT_HOOKS" = "1" ]; then
    log "running gclient runhooks"
    gclient runhooks
  fi
}

patch_ssl_roots() {
  export PATH="$WORKDIR/depot_tools:$PATH"
  cd "$WORKDIR/src"

  log "generating ssl_roots.h from $ROOT_BUNDLE_URL"
  vpython3 tools_webrtc/sslroots/generate_sslroots.py "$ROOT_BUNDLE_URL"
  mv ssl_roots.h rtc_base/ssl_roots.h

  if ! grep -q "ISRG Root X1" rtc_base/ssl_roots.h; then
    log "warning: generated roots do not contain ISRG Root X1"
  fi
}

# Export Zello's WebRTCAGC ObjC wrapper as a public class of WebRTC.framework.
# Copies the wrapper into the tree and wires it into GN (idempotent, anchored
# edits — see patch/agc/apply_agc.sh).
patch_agc() {
  bash "$REPO_ROOT/patch/agc/apply_agc.sh" "$WORKDIR/src"
}

build_xcframework() {
  export PATH="$WORKDIR/depot_tools:$PATH"
  local src_dir="$WORKDIR/src"
  cd "$src_dir"

  if [[ "$OUTPUT_DIR" != "$src_dir"/* ]]; then
    log "output directory must be under $src_dir; overriding to $src_dir/out_ios_libs"
    OUTPUT_DIR="$src_dir/out_ios_libs"
  fi
  mkdir -p "$OUTPUT_DIR"

  log "building WebRTC.xcframework (config=$BUILD_CONFIG target=$DEPLOYMENT_TARGET arches=$IOS_ARCHS)"
  # shellcheck disable=SC2206
  local arch_list=($IOS_ARCHS)
  vpython3 tools_webrtc/ios/build_ios_libs.py \
    --build_config "$BUILD_CONFIG" \
    --deployment-target "$DEPLOYMENT_TARGET" \
    --output-dir "$OUTPUT_DIR" \
    --arch "${arch_list[@]}"

  if [ ! -d "$OUTPUT_DIR/WebRTC.xcframework" ]; then
    log "expected output missing: $OUTPUT_DIR/WebRTC.xcframework"
    exit 1
  fi
  log "build complete"
  du -sh "$OUTPUT_DIR/WebRTC.xcframework"
}

# Strip dSYMs out of the xcframework so the committed zip stays lean. We do not
# keep them — WebRTC is a vendored prebuilt and its internal frames are not
# actionable for us. Remove the now-dangling DebugSymbolsPath from every slice.
strip_dsyms() {
  local xcf="$OUTPUT_DIR/WebRTC.xcframework"
  local info_plist="$xcf/Info.plist"

  log "stripping dSYMs"
  while IFS= read -r dsym_dir; do
    rm -rf "$dsym_dir"
  done < <(find "$xcf" -type d -name dSYMs -prune)

  local i=0
  while /usr/libexec/PlistBuddy -c "Print :AvailableLibraries:$i" "$info_plist" >/dev/null 2>&1; do
    /usr/libexec/PlistBuddy -c "Delete :AvailableLibraries:$i:DebugSymbolsPath" "$info_plist" >/dev/null 2>&1 || true
    i=$((i + 1))
  done
}

# Fail the build if the AGC export regressed (e.g. after a milestone bump):
# every slice must ship the header, list it in the umbrella header, and export
# the class symbol from every architecture in the slice binary.
verify_agc() {
  local xcf="$OUTPUT_DIR/WebRTC.xcframework"
  log "verifying WebRTCAGC export"

  local fw slice arch found=0
  for fw in "$xcf"/*/WebRTC.framework; do
    [ -d "$fw" ] || continue
    found=$((found + 1))
    slice="$(basename "$(dirname "$fw")")"

    if [ ! -f "$fw/Headers/WebRTCAGC.h" ]; then
      log "AGC verify failed: $slice missing Headers/WebRTCAGC.h"
      exit 1
    fi
    if ! grep -q "WebRTCAGC.h" "$fw/Headers/WebRTC.h"; then
      log "AGC verify failed: $slice umbrella header does not import WebRTCAGC.h"
      exit 1
    fi
    for arch in $(lipo -archs "$fw/WebRTC"); do
      if ! nm -gU -arch "$arch" "$fw/WebRTC" | grep -q 'OBJC_CLASS_\$_WebRTCAGC'; then
        log "AGC verify failed: _OBJC_CLASS_\$_WebRTCAGC not exported in $slice ($arch)"
        exit 1
      fi
    done
    log "AGC export OK in $slice"
  done

  if [ "$found" -eq 0 ]; then
    log "AGC verify failed: no framework slices found in $xcf"
    exit 1
  fi
}

# Zip the xcframework into Artifacts/WebRTC.zip with stable, VCS-friendly output.
package_zip() {
  local xcf="$OUTPUT_DIR/WebRTC.xcframework"
  mkdir -p "$ARTIFACTS_DIR"
  local zip_path="$ARTIFACTS_DIR/WebRTC.zip"

  log "zipping -> $zip_path"
  rm -f "$zip_path"
  ( cd "$(dirname "$xcf")" && zip -r -X "$zip_path" "$(basename "$xcf")" -x "*/.*" >/dev/null )

  log "done"
  du -sh "$zip_path"
}

# Commit the rebuilt artifact. Set AUTO_COMMIT=0 to leave it staged-but-uncommitted.
commit_artifact() {
  if [ "$AUTO_COMMIT" != "1" ]; then
    log "AUTO_COMMIT=0, not committing Artifacts/WebRTC.zip"
    return
  fi

  cd "$REPO_ROOT"
  git add Artifacts/WebRTC.zip

  if git diff --cached --quiet -- Artifacts/WebRTC.zip; then
    log "Artifacts/WebRTC.zip unchanged, nothing to commit"
    return
  fi

  git commit -m "Build WebRTC M-milestone $MILESTONE (branch-heads/$MILESTONE)" -- Artifacts/WebRTC.zip
  log "committed Artifacts/WebRTC.zip"

  tag_artifact
}

# Tag the artifact commit with a semver release version (what SPM consumers
# pin against). Pass TAG=x.y.z for non-interactive runs; otherwise prompts.
# Empty input skips tagging.
tag_artifact() {
  local tag="${TAG:-}"

  if [ -z "$tag" ]; then
    if [ ! -t 0 ]; then
      log "no TTY and no TAG set — skipping tag (run: git tag <x.y.z>)"
      return
    fi
    local last_tag
    last_tag="$(git describe --tags --abbrev=0 2>/dev/null || echo "none")"
    printf '[build-webrtc-ios] release tag for this build (semver x.y.z, empty to skip) [last: %s]: ' "$last_tag"
    read -r tag
  fi

  if [ -z "$tag" ]; then
    log "no tag given — skipping (run: git tag <x.y.z> later)"
    return
  fi

  if ! printf '%s' "$tag" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$'; then
    log "invalid semver '$tag' — skipping (run: git tag <x.y.z> later)"
    return
  fi

  git tag "$tag"
  log "tagged $tag — push with: git push origin master $tag"
}

# Remove the ~6GB source checkout after a successful build. Set KEEP_WORKDIR=1
# to skip (next build then reuses the checkout instead of refetching).
cleanup_workdir() {
  if [ "$KEEP_WORKDIR" = "1" ]; then
    log "KEEP_WORKDIR=1, leaving $WORKDIR in place"
    return
  fi
  log "cleaning up build workspace: $WORKDIR"
  rm -rf "$WORKDIR"
}

main() {
  require_cmd git
  require_cmd python3
  require_cmd xcodebuild
  require_cmd zip

  setup_workspace
  sync_sources
  patch_ssl_roots
  patch_agc
  build_xcframework
  strip_dsyms
  verify_agc
  package_zip
  commit_artifact
  cleanup_workdir
}

main "$@"

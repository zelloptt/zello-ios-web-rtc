# zello-web-rtc

WebRTC iOS as a Swift Package. Ships a **prebuilt, patched** `WebRTC.xcframework`
(zipped) via a local SPM `binaryTarget`.

Built from Google's WebRTC source at a pinned milestone, with an updated TLS
root bundle so Let's Encrypt (ISRG) certificates validate. See
[`patch/ssl-roots.md`](patch/ssl-roots.md).

Additionally exports `WebRTCAGC` — Zello's ObjC++ wrapper around WebRTC's
in-tree legacy AGC (`modules/audio_processing/agc/legacy/`) — as a public
class of the framework. See [AGC export](#agc-export) below.

## Use it

```swift
.package(url: "https://github.com/<org>/zello-web-rtc.git", from: "1.0.0")
```

```swift
.target(name: "YourApp", dependencies: ["WebRTC"])
```

SPM downloads the package and unpacks `Artifacts/WebRTC.zip` — nothing else to do.

## Rebuild / bump the WebRTC version (maintainers)

The framework is **not** downloaded — it is built from source. To produce a new
`Artifacts/WebRTC.zip`:

1. Edit [`webrtc.env`](webrtc.env) — bump `MILESTONE` (Chromium milestone →
   `branch-heads/<n>`; `7827` == M149).
2. Run:
   ```sh
   make buildfw
   ```
   Clones `depot_tools` and fetches the ~6GB WebRTC source into `.webrtc-build/`
   (gitignored), builds, then deletes the checkout on success. Full build takes
   tens of minutes. Set `KEEP_WORKDIR=1 make buildfw` to keep the checkout for
   faster follow-up builds.
3. The script commits the regenerated `Artifacts/WebRTC.zip` automatically
   (`AUTO_COMMIT=0` to opt out) and prompts for a semver release tag
   (`TAG=x.y.z` to pass it non-interactively; empty input skips).
4. Push: `git push origin master <tag>`.

### What `make buildfw` does

```
webrtc.env (version pin)
  → fetch Google WebRTC source + pin branch-heads/<MILESTONE>
  → patch rtc_base/ssl_roots.h (Let's Encrypt / ISRG roots)
  → patch/agc/apply_agc.sh (export WebRTCAGC as public framework class)
  → build_ios_libs.py → WebRTC.xcframework
  → strip dSYMs
  → verify_agc (fails the build if the AGC export regressed)
  → zip → Artifacts/WebRTC.zip
```

dSYMs are stripped (vendored prebuilt; internal frames aren't actionable).

### AGC export

The Zello app applies automatic gain control to recorded voice messages via a
small ObjC++ wrapper (`WebRTCAGC`) over the `WebRtcAgc_*` legacy AGC1 C API.
That API is not part of WebRTC's public ObjC surface, so historically the app
vendored a copy of the AGC sources (`MiniWebRTC`). To keep a single source of
AGC code, this repo compiles the wrapper **inside** the framework build against
Google's in-tree AGC sources and exports it as a public ObjC class.

The wrapper is adapted to the current legacy-AGC API (upstream split the old
9-arg `WebRtcAgc_Process` into `WebRtcAgc_Analyze` + a gains-based
`WebRtcAgc_Process` around M80, and `AudioBuffer` went float-only). Behavioral
equivalence with the previously vendored copy was verified **bit-exact** by
`patch/agc/equivalence/run_equivalence.sh`: it builds two host binaries — old
vendored sources with the old call sequence vs M149 sources with the new call
sequence — behind an identical wrapper-faithful driver, runs both over a
deterministic corpus (silence / quiet / loud / level-step / speech-like /
noise at 8, 16, 32 kHz), and diffs outputs sample-by-sample. Re-run it on
milestone bumps (needs the app repo's `MiniWebRTC` checkout via
`MINIWEBRTC_DIR` and a synced checkout via `WEBRTC_SRC`).

How: `patch/agc/apply_agc.sh` (called by the build script right after
`patch_ssl_roots`) copies `patch/agc/RTCWebRTCAGC/WebRTCAGC.{h,mm}` into
`src/sdk/objc/api/agc/` and makes anchored, idempotent GN edits:

- `sdk/BUILD.gn`: adds an `rtc_library("webrtc_agc_objc")` target, adds it to
  `framework_objc`'s deps, and adds the header to the public header list
  (which also feeds the generated umbrella header / modulemap).
- `modules/audio_processing/agc/BUILD.gn`: widens `legacy_agc`'s `visibility`
  to allow the dep from `//sdk`.

**On a milestone bump, `make buildfw` alone is enough for the common case.**
The build fails loudly instead of silently regressing:

- `apply_agc.sh` exits naming the missing anchor if a GN anchor moved —
  fix the anchor in the script, don't hand-edit the checkout.
- `verify_agc` (a build step) fails the build unless every slice ships
  `Headers/WebRTCAGC.h`, imports it from the umbrella `WebRTC.h`, and exports
  `_OBJC_CLASS_$_WebRTCAGC` from every architecture.

Manual follow-ups only when upstream actually changes the AGC:

1. If Google deletes `modules/audio_processing/agc/legacy/`, `apply_agc.sh`
   must also copy the five legacy sources (`analog_agc.{cc,h}`,
   `digital_agc.{cc,h}`, `gain_control.h`) into the tree and grow the
   `webrtc_agc_objc` target accordingly.
2. If the legacy AGC sources changed upstream (check
   `git log <old>..<new> -- modules/audio_processing/agc/legacy/` in the
   checkout), re-run `patch/agc/equivalence/run_equivalence.sh` to re-verify
   behavior against the previously shipped implementation. It needs
   `MINIWEBRTC_DIR` pointing at an app-repo checkout that still contains
   `MiniWebRTC/MiniWebRTC` (a pre-cutover ref once MiniWebRTC is deleted)
   and `WEBRTC_SRC` pointing at the synced checkout.

### Requirements

macOS with Xcode, Python 3, `git`, `zip`. `depot_tools` is cloned automatically.

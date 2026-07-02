# zello-web-rtc

WebRTC iOS as a Swift Package. Ships a **prebuilt, patched** `WebRTC.xcframework`
(zipped) via a local SPM `binaryTarget`.

Built from Google's WebRTC source at a pinned milestone, with an updated TLS
root bundle so Let's Encrypt (ISRG) certificates validate. See
[`patch/ssl-roots.md`](patch/ssl-roots.md).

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
  → build_ios_libs.py → WebRTC.xcframework
  → strip dSYMs
  → zip → Artifacts/WebRTC.zip
```

dSYMs are stripped (vendored prebuilt; internal frames aren't actionable).

### Requirements

macOS with Xcode, Python 3, `git`, `zip`. `depot_tools` is cloned automatically.

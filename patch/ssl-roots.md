# SSL root bundle patch

Upstream WebRTC ships a curated `rtc_base/ssl_roots.h` that **omits the ISRG
roots** used by Let's Encrypt. TLS connections to Let's Encrypt-issued
certificates therefore fail cert validation inside WebRTC's BoringSSL.

## What the build does

`scripts/build_webrtc_xcframework.sh` regenerates `ssl_roots.h` from a full CA
bundle before compiling:

```sh
vpython3 tools_webrtc/sslroots/generate_sslroots.py "$ROOT_BUNDLE_URL"
mv ssl_roots.h rtc_base/ssl_roots.h
```

- `ROOT_BUNDLE_URL` (set in `webrtc.env`): https://curl.se/ca/cacert.pem
- The build asserts the generated header contains `ISRG Root X1`; a missing
  match logs a warning.

## Provenance / bump notes

- Source bundle: curl's `cacert.pem` (Mozilla CA set), fetched at build time.
- The bundle is pulled live each build — re-running picks up curl's latest set.
- If Let's Encrypt validation regresses after a WebRTC milestone bump, confirm
  the ISRG roots still land in `rtc_base/ssl_roots.h`.

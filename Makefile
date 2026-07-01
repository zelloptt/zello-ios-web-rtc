.PHONY: buildfw clean

# Build the pinned WebRTC release into Artifacts/WebRTC.zip.
# Reads webrtc.env for the version + build config.
buildfw:
	bash scripts/build_webrtc_xcframework.sh

# Remove build outputs and any leftover source checkout.
clean:
	rm -rf Artifacts/WebRTC.zip .webrtc-build

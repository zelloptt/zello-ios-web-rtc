// swift-tools-version:5.9
import PackageDescription

// WebRTC.zip is produced by `make buildfw` and committed under Artifacts/.
// Local binaryTarget: SPM unzips it on resolve — consumers add nothing else.
let package = Package(
    name: "WebRTC",
    platforms: [
        .iOS(.v16)
    ],
    products: [
        .library(name: "WebRTC", targets: ["WebRTC"])
    ],
    targets: [
        .binaryTarget(
            name: "WebRTC",
            path: "Artifacts/WebRTC.zip"
        )
    ]
)

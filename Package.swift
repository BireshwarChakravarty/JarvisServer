// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "JARVIS",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "JARVIS", targets: ["JARVIS"]),
    ],
    targets: [
        // Everything that isn't the Mac itself: the conversation, the protocols, the words, the design
        // tokens. It builds and tests anywhere, so most mistakes are caught before a Mac is involved.
        .target(name: "JarvisKit"),
        // The Mac app: audio, speech, windows, the light.
        .executableTarget(name: "JARVIS", dependencies: ["JarvisKit"]),
        .testTarget(name: "JarvisKitTests", dependencies: ["JarvisKit"]),
    ]
)

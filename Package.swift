// swift-tools-version: 6.2
import Foundation
import PackageDescription

// sherpa-onnx's prebuilt libraries (scripts/fetch-sherpa.sh puts them in Vendor/), Mac only
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let sherpaLib = "\(root)/Vendor/sherpa-onnx/lib"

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
        // His voice's engine: sherpa-onnx's C interface (Kokoro, on the Mac).
        .systemLibrary(name: "CSherpaOnnx", path: "Sources/CSherpaOnnx"),
        // The Mac app: audio, speech, windows, the light.
        .executableTarget(
            name: "JARVIS",
            dependencies: ["JarvisKit", .target(name: "CSherpaOnnx", condition: .when(platforms: [.macOS]))],
            linkerSettings: [
                .unsafeFlags(["-L", sherpaLib,
                              "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks",
                              "-Xlinker", "-rpath", "-Xlinker", sherpaLib],
                             .when(platforms: [.macOS])),
            ]),
        .testTarget(name: "JarvisKitTests", dependencies: ["JarvisKit"]),
    ]
)

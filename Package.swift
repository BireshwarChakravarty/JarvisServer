// swift-tools-version:6.0
// JARVIS V3: a native macOS assistant.
//   JarvisCore  — plain logic (protocols, parsing, wake word, memory); builds and tests on any platform.
//   JARVIS      — the Mac app: audio, speech, Gemini Live, Claude Code brain, Mac tools, menu bar.
import PackageDescription

// The Mac app needs Apple's frameworks; elsewhere (Linux CI, quick checks) only the core is built.
#if os(macOS)
let appProducts: [Product] = [.executable(name: "JARVIS", targets: ["JARVIS"])]
let appTargets: [Target] = [
    .executableTarget(name: "JARVIS", dependencies: ["JarvisCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
]
#else
let appProducts: [Product] = []
let appTargets: [Target] = []
#endif

let package = Package(
    name: "JARVIS",
    platforms: [.macOS(.v14)],
    products: appProducts,
    targets: [
        .target(name: "JarvisCore", swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "JarvisCoreTests", dependencies: ["JarvisCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ] + appTargets
)

// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "llamaWhisper",
    platforms: [.macOS("15.0")],
    products: [
        .executable(name: "llamaWhisper", targets: ["LlamaWhisper"]),
        .executable(name: "llama-bench", targets: ["LlamaBench"])
    ],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.7"),
        .package(url: "https://github.com/argmaxinc/argmax-oss-swift.git", exact: "1.1.1")
    ],
    targets: [
        .target(name: "LlamaCore", dependencies: [
            .product(name: "FluidAudio", package: "FluidAudio"),
            .product(name: "WhisperKit", package: "argmax-oss-swift")
        ]),
        .executableTarget(name: "LlamaWhisper", dependencies: ["LlamaCore"]),
        .executableTarget(name: "LlamaBench", dependencies: ["LlamaCore"]),
        .testTarget(name: "LlamaCoreTests", dependencies: ["LlamaCore"]),
        .testTarget(name: "LlamaWhisperTests", dependencies: ["LlamaWhisper", "LlamaCore"])
    ],
    swiftLanguageModes: [.v5]
)

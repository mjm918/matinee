// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Matinee",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "MatineeCore", targets: ["MatineeCore"]),
        .executable(name: "Matinee", targets: ["Matinee"]),
        .executable(name: "matinee-cli", targets: ["matinee-cli"]),
    ],
    targets: [
        // The film engine, the looks and the agent's brain. No windows and no screen recording here, so it can be tested.
        .target(name: "MatineeCore", path: "Sources/MatineeCore"),
        .executableTarget(name: "Matinee", dependencies: ["MatineeCore"], path: "Sources/Matinee"),
        // `matinee mcp`: how agents such as Claude Code reach the app.
        .executableTarget(name: "matinee-cli", dependencies: ["MatineeCore"], path: "Sources/matinee-cli"),
        .testTarget(name: "MatineeCoreTests", dependencies: ["MatineeCore"], path: "Tests/MatineeCoreTests"),
    ],
    swiftLanguageModes: [.v5]
)

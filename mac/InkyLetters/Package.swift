// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "InkyLetters",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "InkyLettersCore", targets: ["InkyLettersCore"]),
        .executable(name: "InkyLetters", targets: ["InkyLetters"]),
    ],
    targets: [
        .target(
            name: "InkyLettersCore",
            path: "Sources/InkyLettersCore"
        ),
        .executableTarget(
            name: "InkyLetters",
            dependencies: ["InkyLettersCore"],
            path: "Sources/InkyLetters"
        ),
        .executableTarget(
            name: "InkBench",
            dependencies: ["InkyLettersCore"],
            path: "Sources/InkBench"
        ),
        .testTarget(
            name: "InkyLettersTests",
            dependencies: ["InkyLettersCore"],
            path: "Tests/InkyLettersTests"
        ),
    ]
)

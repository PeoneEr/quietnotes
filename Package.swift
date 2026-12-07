// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "QuietNotes",
    platforms: [
        .macOS(.v13)
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.0")
    ],
    targets: [
        .executableTarget(
            name: "QuietNotes",
            dependencies: [
                .product(name: "Sparkle", package: "Sparkle")
            ],
            path: "Sources/QuietNotes"
        ),
        .testTarget(
            name: "QuietNotesTests",
            dependencies: ["QuietNotes"],
            path: "Tests/QuietNotesTests"
        )
    ]
)

// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "QuietNotes",
    platforms: [
        .macOS(.v13)
    ],
    targets: [
        .executableTarget(
            name: "QuietNotes",
            path: "Sources/QuietNotes"
        ),
        .testTarget(
            name: "QuietNotesTests",
            dependencies: ["QuietNotes"],
            path: "Tests/QuietNotesTests"
        )
    ]
)

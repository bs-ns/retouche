// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Retouche",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Retouche",
            path: "Sources/Retouche"
        )
    ]
)

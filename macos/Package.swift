// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "XBoardGlass",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "ChessCore"),
        .executableTarget(name: "XBoardGlass", dependencies: ["ChessCore"]),
        .testTarget(name: "ChessCoreTests", dependencies: ["ChessCore"]),
    ]
)

// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ClipVault",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "ClipVaultKit", linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "ClipVault", dependencies: ["ClipVaultKit"]),
        // A plain executable, because XCTest needs full Xcode.
        .executableTarget(name: "Checks", dependencies: ["ClipVaultKit"]),
    ]
)

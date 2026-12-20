// swift-tools-version: 6.0
import PackageDescription
import Foundation

let package = Package(
    name: "RoomAir",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "RoomAir", targets: ["RoomAir"])],
    targets: [
        .target(name: "AirCore"),
        .target(name: "AirPrivacy"),
        .executableTarget(name: "RoomAir", dependencies: ["AirCore", "AirPrivacy"])
    ],
    swiftLanguageModes: [.v5]
)

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
if FileManager.default.fileExists(atPath: root.appendingPathComponent("Tests/RoomAirTests").path) {
    package.targets += [
        .testTarget(name: "AirCoreTests", dependencies: ["AirCore"]),
        .testTarget(name: "AirPrivacyTests", dependencies: ["AirPrivacy"]),
        .testTarget(name: "RoomAirTests", dependencies: ["RoomAir", "AirCore", "AirPrivacy"])
    ]
}

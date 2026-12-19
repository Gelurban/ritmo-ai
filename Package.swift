// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "QuotaCore",
    defaultLocalization: "es",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "QuotaCore", targets: ["QuotaCore"]),
        .library(name: "RitmoClient", targets: ["RitmoClient"]),
        .library(name: "RitmoUI", targets: ["RitmoUI"]),
    ],
    targets: [
        .target(name: "QuotaCore"),
        .target(name: "RitmoClient", dependencies: ["QuotaCore"]),
        .target(name: "RitmoUI", dependencies: ["QuotaCore"]),
        .testTarget(name: "QuotaCoreTests", dependencies: ["QuotaCore"]),
        .testTarget(name: "RitmoClientTests", dependencies: ["RitmoClient", "QuotaCore"]),
        .testTarget(name: "RitmoUITests", dependencies: ["RitmoUI", "QuotaCore"]),
    ]
)

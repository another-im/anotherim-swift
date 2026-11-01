// swift-tools-version: 6.0
// The UI redesign, phase 1: what the new screens show, as plain values, and
// the rules that turn the wire's words into them (one place each, tested).
// Foundation only: everything here, fixtures included, runs on Linux.
import PackageDescription

let package = Package(
    name: "AnotherModels",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "AnotherModels", targets: ["AnotherModels"]),
        .library(name: "AnotherModelsFixtures", targets: ["AnotherModelsFixtures"])
    ],
    dependencies: [.package(path: "../AnotherComponents")],
    targets: [
        .target(name: "AnotherModels", dependencies: [.product(name: "AnotherFormat", package: "AnotherComponents")]),
        .target(name: "AnotherModelsFixtures", dependencies: ["AnotherModels"]),
        .testTarget(name: "AnotherModelsTests", dependencies: ["AnotherModels", "AnotherModelsFixtures"])
    ]
)

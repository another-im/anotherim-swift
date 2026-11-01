// swift-tools-version: 6.0
// The UI redesign, phase 2: the PIN gate. LockCore is the screen's logic and
// the PIN's rules (Foundation and Observation, tested on Linux); LockUI is
// left out of the manifest there.
import PackageDescription

var products: [Product] = [.library(name: "LockCore", targets: ["LockCore"])]
var dependencies: [Package.Dependency] = [.package(path: "../AnotherModels")]
var targets: [Target] = [
    .target(name: "LockCore", dependencies: [.product(name: "AnotherModels", package: "AnotherModels")]),
    .testTarget(name: "LockCoreTests", dependencies: [
        "LockCore",
        .product(name: "AnotherModelsFixtures", package: "AnotherModels")
    ])
]
#if !os(Linux)
dependencies.append(.package(path: "../AnotherDesign"))
products.append(.library(name: "LockUI", targets: ["LockUI"]))
targets.append(.target(
    name: "LockUI",
    dependencies: [
        "LockCore",
        .product(name: "AnotherDesign", package: "AnotherDesign"),
        .product(name: "AnotherModelsFixtures", package: "AnotherModels")
    ],
    resources: [.process("Localizable.xcstrings")]
))
#endif

let package = Package(
    name: "FeatureLock",
    defaultLocalization: "en",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: products,
    dependencies: dependencies,
    targets: targets
)

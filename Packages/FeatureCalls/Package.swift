// swift-tools-version: 6.0
// The UI redesign, phase 5: the calls, their log and the call screen:
// the one-to-one call, the group call, the bar of a folded one. CallsCore is
// its logic (Foundation and Observation, tested on Linux); CallsUI is left
// out of the manifest there.
import PackageDescription

var products: [Product] = [.library(name: "CallsCore", targets: ["CallsCore"])]
var dependencies: [Package.Dependency] = [.package(path: "../AnotherModels")]
var targets: [Target] = [
    .target(name: "CallsCore", dependencies: [.product(name: "AnotherModels", package: "AnotherModels")]),
    .testTarget(name: "CallsCoreTests", dependencies: [
        "CallsCore",
        .product(name: "AnotherModelsFixtures", package: "AnotherModels")
    ])
]
#if !os(Linux)
dependencies.append(.package(path: "../AnotherDesign"))
dependencies.append(.package(path: "../AnotherComponents"))
products.append(.library(name: "CallsUI", targets: ["CallsUI"]))
targets.append(.target(
    name: "CallsUI",
    dependencies: [
        "CallsCore",
        .product(name: "AnotherDesign", package: "AnotherDesign"),
        .product(name: "AnotherComponents", package: "AnotherComponents"),
        .product(name: "AnotherModelsFixtures", package: "AnotherModels")
    ],
    resources: [.process("Localizable.xcstrings")]
))
#endif

let package = Package(
    name: "FeatureCalls",
    defaultLocalization: "en",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: products,
    dependencies: dependencies,
    targets: targets
)

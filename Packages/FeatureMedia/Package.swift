// swift-tools-version: 6.0
// The UI redesign, phase 4: a chat's media, the viewer and the gallery:
// pictures and videos one by one, and every file, voice note and link by month. MediaCore is its
// logic (Foundation and Observation, tested on Linux); MediaUI is left out
// of the manifest there.
import PackageDescription

var products: [Product] = [.library(name: "MediaCore", targets: ["MediaCore"])]
var dependencies: [Package.Dependency] = [.package(path: "../AnotherModels")]
var targets: [Target] = [
    .target(name: "MediaCore", dependencies: [.product(name: "AnotherModels", package: "AnotherModels")]),
    .testTarget(name: "MediaCoreTests", dependencies: [
        "MediaCore",
        .product(name: "AnotherModelsFixtures", package: "AnotherModels")
    ])
]
#if !os(Linux)
dependencies.append(.package(path: "../AnotherDesign"))
dependencies.append(.package(path: "../AnotherComponents"))
products.append(.library(name: "MediaUI", targets: ["MediaUI"]))
targets.append(.target(
    name: "MediaUI",
    dependencies: [
        "MediaCore",
        .product(name: "AnotherDesign", package: "AnotherDesign"),
        .product(name: "AnotherComponents", package: "AnotherComponents"),
        .product(name: "AnotherModelsFixtures", package: "AnotherModels")
    ],
    resources: [.process("Localizable.xcstrings")]
))
#endif

let package = Package(
    name: "FeatureMedia",
    defaultLocalization: "en",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: products,
    dependencies: dependencies,
    targets: targets
)

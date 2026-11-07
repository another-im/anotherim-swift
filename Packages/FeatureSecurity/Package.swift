// swift-tools-version: 6.0
// Encryption keys and certificates: a chat's
// OMEMO devices and their trust, a room's encryption, the account's own
// devices, and the server certificates accepted or asked about.
// SecurityCore is its logic (Foundation and Observation, tested on Linux);
// SecurityUI is left out of the manifest there.
import PackageDescription

var products: [Product] = [.library(name: "SecurityCore", targets: ["SecurityCore"])]
var dependencies: [Package.Dependency] = [.package(path: "../AnotherModels")]
var targets: [Target] = [
    .target(name: "SecurityCore", dependencies: [.product(name: "AnotherModels", package: "AnotherModels")]),
    .testTarget(name: "SecurityCoreTests", dependencies: [
        "SecurityCore",
        .product(name: "AnotherModelsFixtures", package: "AnotherModels")
    ])
]
#if !os(Linux)
dependencies.append(.package(path: "../AnotherDesign"))
dependencies.append(.package(path: "../AnotherComponents"))
products.append(.library(name: "SecurityUI", targets: ["SecurityUI"]))
targets.append(.target(
    name: "SecurityUI",
    dependencies: [
        "SecurityCore",
        .product(name: "AnotherDesign", package: "AnotherDesign"),
        .product(name: "AnotherComponents", package: "AnotherComponents"),
        .product(name: "AnotherFormat", package: "AnotherComponents"),
        .product(name: "AnotherModelsFixtures", package: "AnotherModels")
    ],
    resources: [.process("Localizable.xcstrings")]
))
#endif

let package = Package(
    name: "FeatureSecurity",
    defaultLocalization: "en",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: products,
    dependencies: dependencies,
    targets: targets
)

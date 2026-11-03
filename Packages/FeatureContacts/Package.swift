// swift-tools-version: 6.0
// The contacts tab: every enabled account's roster by letter,
// searched, and what can be done to a contact. ContactsCore is
// its logic (Foundation and Observation, tested on Linux); ContactsUI is left
// out of the manifest there.
import PackageDescription

var products: [Product] = [.library(name: "ContactsCore", targets: ["ContactsCore"])]
var dependencies: [Package.Dependency] = [.package(path: "../AnotherModels")]
var targets: [Target] = [
    .target(name: "ContactsCore", dependencies: [.product(name: "AnotherModels", package: "AnotherModels")]),
    .testTarget(name: "ContactsCoreTests", dependencies: [
        "ContactsCore",
        .product(name: "AnotherModelsFixtures", package: "AnotherModels")
    ])
]
#if !os(Linux)
dependencies.append(.package(path: "../AnotherDesign"))
dependencies.append(.package(path: "../AnotherComponents"))
products.append(.library(name: "ContactsUI", targets: ["ContactsUI"]))
targets.append(.target(
    name: "ContactsUI",
    dependencies: [
        "ContactsCore",
        .product(name: "AnotherDesign", package: "AnotherDesign"),
        .product(name: "AnotherComponents", package: "AnotherComponents"),
        .product(name: "AnotherModelsFixtures", package: "AnotherModels")
    ],
    resources: [.process("Localizable.xcstrings")]
))
#endif

let package = Package(
    name: "FeatureContacts",
    defaultLocalization: "en",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: products,
    dependencies: dependencies,
    targets: targets
)

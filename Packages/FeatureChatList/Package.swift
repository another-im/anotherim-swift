// swift-tools-version: 6.0
// The chat list. ChatListCore is the screen's logic
// (Foundation and Observation, tested on Linux); ChatListUI is
// left out of the manifest there.
import PackageDescription

var products: [Product] = [.library(name: "ChatListCore", targets: ["ChatListCore"])]
var dependencies: [Package.Dependency] = [.package(path: "../AnotherModels")]
var targets: [Target] = [
    .target(name: "ChatListCore", dependencies: [.product(name: "AnotherModels", package: "AnotherModels")]),
    .testTarget(name: "ChatListCoreTests", dependencies: [
        "ChatListCore",
        .product(name: "AnotherModelsFixtures", package: "AnotherModels")
    ])
]
#if !os(Linux)
dependencies += [.package(path: "../AnotherComponents"), .package(path: "../AnotherDesign")]
products.append(.library(name: "ChatListUI", targets: ["ChatListUI"]))
targets.append(.target(
    name: "ChatListUI",
    dependencies: [
        "ChatListCore",
        .product(name: "AnotherDesign", package: "AnotherDesign"),
        .product(name: "AnotherComponents", package: "AnotherComponents"),
        .product(name: "AnotherModelsFixtures", package: "AnotherModels")
    ],
    resources: [.process("Localizable.xcstrings")]
))
#endif

let package = Package(
    name: "FeatureChatList",
    defaultLocalization: "en",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: products,
    dependencies: dependencies,
    targets: targets
)

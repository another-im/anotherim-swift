// swift-tools-version: 6.0
// The UI redesign, phase 3: the chat list. ChatListCore is the screen's logic
// (Foundation and Observation, tested on Linux); ChatListUI is
// left out of the manifest there.
import PackageDescription

var products: [Product] = [.library(name: "ChatListCore", targets: ["ChatListCore"])]
var dependencies: [Package.Dependency] = [.package(path: "../AnotherModels"), .package(path: "../AnotherComponents")]
var targets: [Target] = [
    .target(name: "ChatListCore", dependencies: [
        .product(name: "AnotherModels", package: "AnotherModels"),
        .product(name: "AnotherFormat", package: "AnotherComponents")
    ]),
    .testTarget(name: "ChatListCoreTests", dependencies: [
        "ChatListCore",
        .product(name: "AnotherModelsFixtures", package: "AnotherModels"),
        .product(name: "AnotherFormat", package: "AnotherComponents")
    ])
]
#if !os(Linux)
dependencies.append(.package(path: "../AnotherDesign"))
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

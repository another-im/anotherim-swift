// swift-tools-version: 6.0
// The conversation. ConversationCore is the
// screen's logic (the window of history, its rows, the composer, drafts;
// Foundation and Observation, tested on Linux); ConversationUI is left out
// of the manifest there.
import PackageDescription

var products: [Product] = [.library(name: "ConversationCore", targets: ["ConversationCore"])]
var dependencies: [Package.Dependency] = [.package(path: "../AnotherModels")]
var targets: [Target] = [
    .target(name: "ConversationCore", dependencies: [.product(name: "AnotherModels", package: "AnotherModels")]),
    .testTarget(name: "ConversationCoreTests", dependencies: [
        "ConversationCore",
        .product(name: "AnotherModelsFixtures", package: "AnotherModels")
    ])
]
#if !os(Linux)
dependencies += [.package(path: "../AnotherComponents"), .package(path: "../AnotherDesign")]
products.append(.library(name: "ConversationUI", targets: ["ConversationUI"]))
targets.append(.target(
    name: "ConversationUI",
    dependencies: [
        "ConversationCore",
        .product(name: "AnotherDesign", package: "AnotherDesign"),
        .product(name: "AnotherComponents", package: "AnotherComponents"),
        .product(name: "AnotherModelsFixtures", package: "AnotherModels")
    ],
    resources: [.process("Localizable.xcstrings")]
))
#endif

let package = Package(
    name: "FeatureConversation",
    defaultLocalization: "en",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: products,
    dependencies: dependencies,
    targets: targets
)

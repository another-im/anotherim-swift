// swift-tools-version: 6.0
// The UI redesign, phase 3: the conversation. ConversationCore is the
// screen's logic (the window of history, its rows, the composer, drafts;
// Foundation and Observation, tested on Linux); ConversationUI is left out
// of the manifest there.
import PackageDescription

var products: [Product] = [.library(name: "ConversationCore", targets: ["ConversationCore"])]
var dependencies: [Package.Dependency] = [.package(path: "../AnotherModels"), .package(path: "../AnotherComponents")]
var targets: [Target] = [
    .target(name: "ConversationCore", dependencies: [
        .product(name: "AnotherModels", package: "AnotherModels"),
        .product(name: "AnotherFormat", package: "AnotherComponents")
    ]),
    .testTarget(name: "ConversationCoreTests", dependencies: [
        "ConversationCore",
        .product(name: "AnotherModelsFixtures", package: "AnotherModels"),
        .product(name: "AnotherFormat", package: "AnotherComponents")
    ])
]
#if !os(Linux)
dependencies.append(.package(path: "../AnotherDesign"))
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

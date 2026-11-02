// swift-tools-version: 6.0
// The UI redesign, phase 4: a chat's details, the page beside or after it:
// the contact or the room, its people, mute, encryption. ChatDetailsCore is its
// logic (Foundation and Observation, tested on Linux); ChatDetailsUI is left out
// of the manifest there.
import PackageDescription

var products: [Product] = [.library(name: "ChatDetailsCore", targets: ["ChatDetailsCore"])]
var dependencies: [Package.Dependency] = [.package(path: "../AnotherModels")]
var targets: [Target] = [
    .target(name: "ChatDetailsCore", dependencies: [.product(name: "AnotherModels", package: "AnotherModels")]),
    .testTarget(name: "ChatDetailsCoreTests", dependencies: [
        "ChatDetailsCore",
        .product(name: "AnotherModelsFixtures", package: "AnotherModels")
    ])
]
#if !os(Linux)
dependencies.append(.package(path: "../AnotherDesign"))
dependencies.append(.package(path: "../AnotherComponents"))
products.append(.library(name: "ChatDetailsUI", targets: ["ChatDetailsUI"]))
targets.append(.target(
    name: "ChatDetailsUI",
    dependencies: [
        "ChatDetailsCore",
        .product(name: "AnotherDesign", package: "AnotherDesign"),
        .product(name: "AnotherComponents", package: "AnotherComponents"),
        .product(name: "AnotherModelsFixtures", package: "AnotherModels")
    ],
    resources: [.process("Localizable.xcstrings")]
))
#endif

let package = Package(
    name: "FeatureChatDetails",
    defaultLocalization: "en",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: products,
    dependencies: dependencies,
    targets: targets
)

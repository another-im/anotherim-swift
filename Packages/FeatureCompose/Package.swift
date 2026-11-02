// swift-tools-version: 6.0
// The UI redesign, phase 3: new chat, add contact, join and new group, the
// recipient picker and the contact requests. ComposeCore is the screens'
// logic (Foundation and Observation, tested on Linux); ComposeUI is left out
// of the manifest there.
import PackageDescription

var products: [Product] = [.library(name: "ComposeCore", targets: ["ComposeCore"])]
var dependencies: [Package.Dependency] = [.package(path: "../AnotherModels")]
var targets: [Target] = [
    .target(name: "ComposeCore", dependencies: [.product(name: "AnotherModels", package: "AnotherModels")]),
    .testTarget(name: "ComposeCoreTests", dependencies: [
        "ComposeCore",
        .product(name: "AnotherModelsFixtures", package: "AnotherModels")
    ])
]
#if !os(Linux)
dependencies.append(.package(path: "../AnotherDesign"))
dependencies.append(.package(path: "../AnotherComponents"))
products.append(.library(name: "ComposeUI", targets: ["ComposeUI"]))
targets.append(.target(
    name: "ComposeUI",
    dependencies: [
        "ComposeCore",
        .product(name: "AnotherDesign", package: "AnotherDesign"),
        .product(name: "AnotherComponents", package: "AnotherComponents"),
        .product(name: "AnotherModelsFixtures", package: "AnotherModels")
    ],
    resources: [.process("Localizable.xcstrings")]
))
#endif

let package = Package(
    name: "FeatureCompose",
    defaultLocalization: "en",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: products,
    dependencies: dependencies,
    targets: targets
)

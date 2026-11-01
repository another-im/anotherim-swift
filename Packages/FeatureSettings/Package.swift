// swift-tools-version: 6.0
// The UI redesign, phase 2: the settings. SettingsCore is the screens' logic
// (Foundation and Observation, tested on Linux); SettingsUI is
// left out of the manifest there.
import PackageDescription

var products: [Product] = [.library(name: "SettingsCore", targets: ["SettingsCore"])]
var dependencies: [Package.Dependency] = [.package(path: "../AnotherModels")]
var targets: [Target] = [
    .target(name: "SettingsCore", dependencies: [.product(name: "AnotherModels", package: "AnotherModels")]),
    .testTarget(name: "SettingsCoreTests", dependencies: [
        "SettingsCore",
        .product(name: "AnotherModelsFixtures", package: "AnotherModels")
    ])
]
#if !os(Linux)
dependencies.append(.package(path: "../AnotherDesign"))
dependencies.append(.package(path: "../AnotherComponents"))
products.append(.library(name: "SettingsUI", targets: ["SettingsUI"]))
targets.append(.target(
    name: "SettingsUI",
    dependencies: [
        "SettingsCore",
        .product(name: "AnotherDesign", package: "AnotherDesign"),
        .product(name: "AnotherComponents", package: "AnotherComponents"),
        .product(name: "AnotherModelsFixtures", package: "AnotherModels")
    ],
    resources: [.process("Localizable.xcstrings")]
))
#endif

let package = Package(
    name: "FeatureSettings",
    defaultLocalization: "en",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: products,
    dependencies: dependencies,
    targets: targets
)

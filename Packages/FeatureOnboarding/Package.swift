// swift-tools-version: 6.0
// The UI redesign, phase 2: signing in and up (anotherim-js's logic). OnboardingCore is the screens' logic
// (Foundation and Observation, tested on Linux); OnboardingUI is
// left out of the manifest there.
import PackageDescription

var products: [Product] = [.library(name: "OnboardingCore", targets: ["OnboardingCore"])]
var dependencies: [Package.Dependency] = [.package(path: "../AnotherModels"), .package(path: "../AnotherComponents")]
var targets: [Target] = [
    .target(name: "OnboardingCore", dependencies: [
        .product(name: "AnotherModels", package: "AnotherModels"),
        .product(name: "AnotherFormat", package: "AnotherComponents")
    ]),
    .testTarget(name: "OnboardingCoreTests", dependencies: [
        "OnboardingCore",
        .product(name: "AnotherModelsFixtures", package: "AnotherModels"),
        .product(name: "AnotherFormat", package: "AnotherComponents")
    ])
]
#if !os(Linux)
dependencies.append(.package(path: "../AnotherDesign"))
products.append(.library(name: "OnboardingUI", targets: ["OnboardingUI"]))
targets.append(.target(
    name: "OnboardingUI",
    dependencies: [
        "OnboardingCore",
        .product(name: "AnotherDesign", package: "AnotherDesign"),
        .product(name: "AnotherComponents", package: "AnotherComponents"),
        .product(name: "AnotherModelsFixtures", package: "AnotherModels")
    ],
    resources: [.process("Localizable.xcstrings")]
))
#endif

let package = Package(
    name: "FeatureOnboarding",
    defaultLocalization: "en",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: products,
    dependencies: dependencies,
    targets: targets
)

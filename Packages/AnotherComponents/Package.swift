// swift-tools-version: 6.0
// What more than one screen shows. AnotherFormat is
// Foundation only (text and small types, tested on Linux); the SwiftUI target
// is left out of the manifest there.
import PackageDescription

var products: [Product] = [.library(name: "AnotherFormat", targets: ["AnotherFormat"])]
var targets: [Target] = [
    .target(name: "AnotherFormat"),
    .testTarget(name: "AnotherFormatTests", dependencies: ["AnotherFormat"])
]
var dependencies: [Package.Dependency] = []
#if !os(Linux)
dependencies.append(.package(path: "../AnotherDesign"))
products.append(.library(name: "AnotherComponents", targets: ["AnotherComponents"]))
targets.append(.target(name: "AnotherComponents", dependencies: ["AnotherFormat", "AnotherDesign"], resources: [.process("Localizable.xcstrings")]))
#endif

let package = Package(
    name: "AnotherComponents",
    defaultLocalization: "en",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: products,
    dependencies: dependencies,
    targets: targets
)

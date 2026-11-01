// swift-tools-version: 6.0
// The UI redesign, phase 1: the new UI's colours, type roles, metrics and glass.
// The tests read the colour catalog's JSON, so `swift test` runs on Linux; the
// SwiftUI target is left out of the manifest there.
import PackageDescription

var products: [Product] = []
var targets: [Target] = [
    .testTarget(name: "AnotherDesignTests")
]
#if !os(Linux)
products.append(.library(name: "AnotherDesign", targets: ["AnotherDesign"]))
targets.append(.target(name: "AnotherDesign", resources: [.process("Colors.xcassets")]))
#endif

let package = Package(
    name: "AnotherDesign",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: products,
    targets: targets
)

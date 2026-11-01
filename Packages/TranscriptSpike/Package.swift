// swift-tools-version: 6.2
// UI-REDESIGN.md, phase 0: is a SwiftUI ScrollView + LazyVStack transcript
// good enough for the chat (10 000 messages, older ones prepended without a
// jump, new ones sticking to the bottom, a jump to any id)? Thrown away once
// answered. The Core target is Foundation + Observation, so `swift test`
// runs on Linux; the UI target is left out of the manifest there.
import PackageDescription

var products: [Product] = [.library(name: "TranscriptSpikeCore", targets: ["TranscriptSpikeCore"])]
var targets: [Target] = [
    .target(name: "TranscriptSpikeCore"),
    .testTarget(name: "TranscriptSpikeCoreTests", dependencies: ["TranscriptSpikeCore"]),
]
#if !os(Linux)
products.append(.library(name: "TranscriptSpikeUI", targets: ["TranscriptSpikeUI"]))
targets.append(.target(name: "TranscriptSpikeUI", dependencies: ["TranscriptSpikeCore"]))
#endif

let package = Package(
    name: "TranscriptSpike",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: products,
    targets: targets
)

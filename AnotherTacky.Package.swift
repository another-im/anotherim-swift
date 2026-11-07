// swift-tools-version: 6.0
// The Tacky backend as a Swift package, for iOS 18 and macOS 15 on. `make backend`
// copies this file beside build/backend/AnotherTacky/AnotherTacky.xcframework
// in place of the iOS-only one the backend's platforms/ios.mk writes; the
// Sources/ it names are ios.mk's.
import PackageDescription

let package = Package(
    name: "AnotherTacky",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "AnotherTacky", targets: ["AnotherTacky"])],
    targets: [
        .binaryTarget(name: "CTacky", path: "AnotherTacky.xcframework"),
        .target(
            name: "AnotherTacky",
            dependencies: ["CTacky"],
            path: "Sources/AnotherTacky",
            linkerSettings: [
                .linkedLibrary("z"),
                .linkedFramework("CoreFoundation"),
                // The desktop archive's TLS stacks: the system trust store
                // (Security) and the proxy settings libcurl asks for
                // (SystemConfiguration), as anotherim-js's build.rs links them.
                .linkedFramework("Security", .when(platforms: [.macOS])),
                .linkedFramework("SystemConfiguration", .when(platforms: [.macOS])),
            ]
        ),
    ]
)

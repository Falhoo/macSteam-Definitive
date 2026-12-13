// swift-tools-version: 6.2
import Foundation
import PackageDescription

// MacGameFix's sources, built as a library so macSteam's window can host its
// pages. The fix catalog (fixes/, engine/modules, games.json) is not a SwiftPM
// resource: MacGameFix reads Bundle.main's Resources folder, which build.sh
// fills, so that a catalog downloaded at run time can stand in for it.
let package = Package(
    name: "MacGameFixKit",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "MacGameFixKit", targets: ["MacGameFixKit"]),
    ],
    targets: [
        .target(
            name: "MacGameFixKit",
            path: "Sources/MacGameFixKit",
            // MacGameFix is written for Swift 5's rules (it builds with plain swiftc
            // in its own app); this keeps its own code compiling unchanged.
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)

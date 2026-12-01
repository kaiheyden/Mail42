// swift-tools-version:5.9
// Mail42 für den Mac: SwiftUI-Oberfläche über dem gemeinsamen Rust-Kern.
// Gebaut wird mit apps/macos/build.sh (Kern, Swift-Brücke, App-Paket und .dmg in einem Schritt).
import PackageDescription
import Foundation

// Der Kern liegt als fertige Bibliothek (für Apple-Silicon und Intel) in target/mac.
let packageDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let coreLibDir = packageDir + "/../../target/mac"

let package = Package(
    name: "Mail42",
    platforms: [.macOS(.v13)],
    targets: [
        .systemLibrary(name: "Mail42CoreFFI", path: "Sources/Mail42CoreFFI"),
        .executableTarget(
            name: "Mail42",
            dependencies: ["Mail42CoreFFI"],
            path: "Sources/Mail42",
            linkerSettings: [
                .unsafeFlags(["-L", coreLibDir]),
                .linkedLibrary("mail42_core"),
                .linkedFramework("Security"),
                .linkedFramework("SystemConfiguration"),
                .linkedFramework("CoreFoundation"),
                .linkedLibrary("iconv"),
                .linkedLibrary("resolv"),
            ]
        ),
    ]
)

// swift-tools-version:6.0
import PackageDescription

// Muesca: app propia para aprovechar el notch del MacBook.
// Se construye con SwiftPM porque esta Mac solo tiene Command Line Tools (sin Xcode);
// el .app se ensambla a mano en Scripts/build-app.sh.
let package = Package(
    name: "Muesca",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(
            name: "Muesca",
            path: "Sources/Muesca",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.linkedFramework("Carbon"), .linkedFramework("ScriptingBridge")]
        )
    ]
)

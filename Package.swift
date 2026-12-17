// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Tappy",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "Tappy",
            path: "Sources/Tappy",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("Network"),
                .linkedFramework("CryptoKit"),
                .linkedFramework("Security"),
                .linkedFramework("ServiceManagement"),
                .linkedLibrary("sqlite3")
            ]
        )
    ]
)

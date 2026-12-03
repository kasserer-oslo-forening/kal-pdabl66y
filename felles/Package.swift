// swift-tools-version: 6.0
// Felles kode for Tors apper (startet 3.12.2026). Se README.md.
import PackageDescription

let package = Package(
    name: "Felles",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [
        .library(name: "Felles", targets: ["Felles"])
    ],
    targets: [
        .target(name: "Felles", path: "Sources/Felles")
    ],
    // Appene bygges i Swift 5-modus; pakken følger dem
    swiftLanguageModes: [.v5]
)

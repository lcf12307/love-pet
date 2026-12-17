// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CareGuides",
    platforms: [.iOS(.v17)],
    products: [.library(name: "CareGuides", targets: ["CareGuides"])],
    targets: [
        .target(name: "CareGuides", resources: [.copy("Resources/Posters"), .process("Resources/guides.json")])
    ]
)

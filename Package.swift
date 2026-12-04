// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "MacDiskCleaner",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "MacDiskCleaner", targets: ["MacDiskCleaner"])
    ],
    targets: [
        .executableTarget(
            name: "MacDiskCleaner",
            path: "Sources/MacDiskCleaner"
        )
    ]
)

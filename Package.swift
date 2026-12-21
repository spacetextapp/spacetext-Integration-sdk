// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "IntegrationProtocol",
    platforms: [.macOS(.v13)],
    products: [.library(name: "IntegrationProtocol", targets: ["IntegrationProtocol"])],
    targets: [.target(name: "IntegrationProtocol", path: "swift")]
)

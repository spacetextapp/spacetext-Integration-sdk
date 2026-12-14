// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ProtocolConsumer",
    platforms: [.macOS(.v13)],
    dependencies: [.package(path: "../sdk")],
    targets: [.executableTarget(name: "Consumer", dependencies: [.product(name: "IntegrationProtocol", package: "sdk")])]
)

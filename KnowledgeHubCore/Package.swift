// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "KnowledgeHubCore",
  platforms: [.iOS(.v18), .macOS(.v14)],
  products: [
    .library(name: "KnowledgeHubCore", targets: ["KnowledgeHubCore"])
  ],
  targets: [
    .target(name: "KnowledgeHubCore"),
    .testTarget(
      name: "KnowledgeHubCoreTests", dependencies: ["KnowledgeHubCore"],
      resources: [.copy("Fixtures")]),
  ]
)

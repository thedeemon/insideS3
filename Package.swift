// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Sphere",
    products: [.executable(name: "Sphere", targets: ["Sphere"])],
    targets: [.executableTarget(name: "Sphere", path: "Sources")]
)

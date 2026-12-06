// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "hightouch_delivery",
    platforms: [.iOS(.v13)],
    products: [.library(name: "hightouch-delivery", targets: ["hightouch_delivery"])],
    dependencies: [
        .package(name: "FlutterFramework", path: "../FlutterFramework"),
        .package(url: "https://github.com/ht-sdks/events-sdk-swift.git", exact: "2.0.0"),
    ],
    targets: [.target(name: "hightouch_delivery", dependencies: [
        .product(name: "FlutterFramework", package: "FlutterFramework"),
        .product(name: "HightouchPush", package: "events-sdk-swift"),
        .product(name: "Hightouch", package: "events-sdk-swift"),
    ])]
)

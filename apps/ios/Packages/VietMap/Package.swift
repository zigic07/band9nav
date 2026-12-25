// swift-tools-version:5.3
import PackageDescription

// Same product and library as github.com/vietmap-company/maps-sdk-ios at the revision that
// tools/ios/fetch-vietmap.sh fetches, but with the library as a local file.
let package = Package(
    name: "VietMap",
    products: [.library(name: "VietMap", targets: ["Mapbox"])],
    targets: [.binaryTarget(name: "Mapbox", path: "VietMap.xcframework")]
)

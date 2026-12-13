// swift-tools-version: 6.2
import PackageDescription

let package = Package(name: "StudioSuite", platforms: [.macOS("27.0")],
    products: [
        .library(name:"StudioHistory",targets:["StudioHistory"]),
        .library(name:"StudioLink",targets:["StudioLink"]),
        .executable(name:"studio-link",targets:["LinkCLI"]),
        .library(name:"StudioBenchKit",targets:["StudioBenchKit"]),
        .executable(name:"studio-bench",targets:["BenchCLI"])
    ],
    targets: [
        .target(name:"StudioHistory"),
        .testTarget(name:"StudioHistoryTests", dependencies:["StudioHistory"], swiftSettings:[.define("STUDIO_SUITE")]),
        .target(name:"StudioLink"),
        .executableTarget(name:"LinkCLI", dependencies:["StudioLink"],path:"Sources/CLI"),
        .testTarget(name:"StudioLinkTests", dependencies:["StudioLink"], swiftSettings:[.define("STUDIO_SUITE")]),
        .target(name:"StudioBenchKit"),
        .executableTarget(name:"BenchCLI", dependencies:["StudioBenchKit"]),
        .testTarget(name:"StudioBenchTests", dependencies:["StudioBenchKit"])
    ])

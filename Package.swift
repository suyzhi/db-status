// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VolumeMonitor",
    platforms: [
        .macOS(.v14)
    ],
    dependencies: [
        .package(
            url: "https://github.com/swiftlang/swift-testing.git",
            revision: "swift-6.2.4-RELEASE"
        )
    ],
    targets: [
        .target(
            name: "VolumeMonitorAtomics",
            publicHeadersPath: "include"
        ),
        .target(
            name: "VolumeMonitorCore"
        ),
        .target(
            name: "VolumeMonitorAudio",
            dependencies: [
                "VolumeMonitorAtomics",
                "VolumeMonitorCore"
            ]
        ),
        .target(
            name: "VolumeMonitorCalibration",
            dependencies: [
                "VolumeMonitorCore",
                "VolumeMonitorAudio"
            ]
        ),
        .executableTarget(
            name: "VolumeMonitor",
            dependencies: [
                "VolumeMonitorCore",
                "VolumeMonitorAudio",
                "VolumeMonitorCalibration"
            ]
        ),
        .testTarget(
            name: "VolumeMonitorTests",
            dependencies: [
                "VolumeMonitorCore",
                "VolumeMonitorAudio",
                "VolumeMonitorCalibration",
                "VolumeMonitor",
                .product(name: "Testing", package: "swift-testing")
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)

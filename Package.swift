// swift-tools-version: 6.2
import PackageDescription

// gaea-plugin-trellis2: Microsoft's TRELLIS.2 (MIT; its DINOv3 conditioner is under the DINOv3 License, "Built with
// DINOv3") as a Gaea plugin on MES Mesh 0.1's mesh.generate: one image to a textured GLB, at three resolutions, each its
// own model with the memory it takes; and Pixal3D (Tencent ARC, MIT) on the two cascade resolutions. One worker executable built on GaeaPluginKit over mlx-trellis2-swift, with
// BiRefNet (mlx-birefnet-swift) for cutting the object out of an opaque picture; packaged as a signed .gaeaplugin by
// scripts/build-plugin.sh.
//
// trellis2-inproc is not part of the plugin: it runs the same packages in-process through MLXServeEngine, with the same
// dependency resolution, lane configurations and requests, as the reference a run through Gaea is compared against.
//
// GAEA_PLUGIN_KIT_PATH points the kit at a local checkout while you work on both.
let kitPath = Context.environment["GAEA_PLUGIN_KIT_PATH"]
// mlx-trellis2-swift vends xatlas through C++ interop, so every target that imports it builds with it too.
let cxx: [SwiftSetting] = [.interoperabilityMode(.Cxx)]

let package = Package(
    name: "gaea-plugin-trellis2",
    platforms: [.macOS(.v26)], // mlx-engine-swift's MLXToolKit requires macOS 26
    dependencies: [
        kitPath.map { .package(path: $0) }
            ?? .package(url: "https://github.com/xocialize-code/gaea-plugin-kit.git", from: "0.14.1"), // 0.14.1 on: the manifest names the engine actually linked (MLXEngineRelease)
        // 0.18.0 adds the card-collapse gate, on by default: a flat structure is redrawn at a derived seed and recorded in
        // the GLB's asset.extras.trellis2, which the worker reports (StructureGateReport, Gaea AB-A-0382).
        // 0.19.0 reports the square a single-view Pixal3D run cut the picture to (AB-A-0395), the crop of the camera the
        // worker passes on as effective.camera (MES RFC 0015, CameraReport).
        // 0.19.1 is 0.19.0 with 0.21.0's simplify (AB-T-0758): a max_faces cut keeps thin shells whole (a hat brim at 2,000
        // faces) instead of shredding them; same engine pins as 0.19.0 (0.20.0 on need mlx-engine-swift 0.87.0).
        // 0.19.2 adds 0.22.0's low-memory decode and its measured lane charges (AB-R-1310); same engine pins.
        // 0.19.3 reports run progress (encode, denoise per step, upsample, decode, postprocess); same GLBs, same pins.
        .package(url: "https://github.com/xocialize/mlx-trellis2-swift.git", exact: "0.19.3"),
        .package(url: "https://github.com/xocialize/mlx-birefnet-swift.git", from: "0.4.3"),
        // mlx-engine-swift 0.83.0, the fleet's (contract 1.67.0, which adds only the typed imageLocate to the 1.66.0 of
        // 0.82.1; the same GLB bytes on the fox at seed 42). Pinned exactly: a later 0.x could add fields to the worker's memory report
        // that GPP v1's closed schema doesn't carry, or a contract Gaea can't decode.
        .package(url: "https://github.com/xocialize/mlx-engine-swift.git", exact: "0.83.0"),
        // The fleet's mlx-swift fork: 0.33.1 is upstream 0.33.0 with the vendored MLX's head-dim-split SDPA routes off,
        // which abort or give wrong attention on M5 (AB-D-0264, AB-R-1009); 0.33.2 adds only ml-explore/mlx#4744, GPU pad
        // past 2^31 elements (AB-A-0332). It
        // replaces the 0.32.4 leak-fix fork (AB-D-0208), whose fix upstream 0.33.0 carries. A root line naming
        // ml-explore's URL would win and drop the patch.
        .package(url: "https://github.com/xocialize/mlx-swift", exact: "0.33.2"),
    ],
    targets: [
        .target(
            name: "Trellis2Plugin",
            dependencies: [
                .product(name: "GaeaPluginKit", package: "gaea-plugin-kit"),
                .product(name: "Trellis2Kit", package: "mlx-trellis2-swift"),
                .product(name: "MLXBiRefNet", package: "mlx-birefnet-swift"),
                .product(name: "MLXToolKit", package: "mlx-engine-swift"),
            ],
            swiftSettings: cxx
        ),
        .executableTarget(
            name: "gaea-trellis2-worker",
            dependencies: [
                "Trellis2Plugin",
                .product(name: "GaeaPluginKit", package: "gaea-plugin-kit"),
            ],
            swiftSettings: cxx
        ),
        .executableTarget(
            name: "trellis2-inproc",
            dependencies: [
                "Trellis2Plugin",
                .product(name: "Trellis2Kit", package: "mlx-trellis2-swift"),
                .product(name: "MLXBiRefNet", package: "mlx-birefnet-swift"),
                .product(name: "MLXToolKit", package: "mlx-engine-swift"),
                .product(name: "MLXServeCore", package: "mlx-engine-swift"),
            ],
            swiftSettings: cxx + [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "Trellis2PluginTests",
            dependencies: ["Trellis2Plugin", .product(name: "GaeaProtocol", package: "gaea-plugin-kit"),
                           .product(name: "GaeaPluginKit", package: "gaea-plugin-kit"), .product(name: "MLXToolKit", package: "mlx-engine-swift")],
            swiftSettings: cxx
        ),
    ]
)

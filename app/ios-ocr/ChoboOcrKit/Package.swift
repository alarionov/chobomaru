// swift-tools-version:5.9
// chobo OCR engines for iOS: "vision" (Apple Vision) and "ppocr" (PP-OCRv6 on ONNX Runtime).
// No Flutter dependency; the Runner's OcrChannel.swift wires it to the `chobo/ocr` channel.
// Frameworks/onnxruntime.xcframework comes from ../fetch-ort.sh (ORT 1.28.0, official NuGet package).
import PackageDescription

let package = Package(
    name: "ChoboOcrKit",
    platforms: [.iOS("15.1")],
    products: [.library(name: "ChoboOcrKit", targets: ["ChoboOcrKit"])],
    // receipt straightening geometry, pure Swift so it tests on the macOS host (cd ../ChoboOcrGeom && swift test)
    dependencies: [.package(path: "../ChoboOcrGeom")],
    targets: [
        .binaryTarget(name: "onnxruntime", path: "Frameworks/onnxruntime.xcframework"),
        .target(
            name: "CChoboOrt", dependencies: ["onnxruntime"], path: "Sources/CChoboOrt",
            linkerSettings: [.linkedLibrary("c++"), .linkedFramework("CoreML"), .linkedFramework("Foundation")]),
        // Pixel loops are ~25x slower at -Onone; optimise even in Debug app builds (allowed for local packages).
        .target(name: "ChoboOcrKit", dependencies: ["CChoboOrt", .product(name: "ChoboOcrGeom", package: "ChoboOcrGeom")], path: "Sources/ChoboOcrKit",
                swiftSettings: [.unsafeFlags(["-O"])]),
        // Simulator check: runs both engines on $CHOBO_OCR_DATA/img/*.jpg (set TEST_RUNNER_CHOBO_OCR_DATA);
        // RotationSetTests: the straightening rotation set in $CHOBO_ROTSET (set TEST_RUNNER_CHOBO_ROTSET).
        .testTarget(name: "ChoboOcrKitTests", dependencies: ["ChoboOcrKit"], path: "Tests/ChoboOcrKitTests"),
    ]
)

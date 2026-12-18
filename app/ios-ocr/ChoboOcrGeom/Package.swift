// swift-tools-version:5.9
// Receipt straightening geometry for the PP-OCR port (pure Swift, no ONNX Runtime), so it builds and tests on
// the macOS host: `swift test` here. ChoboOcrKit depends on it by path (../ChoboOcrGeom).
// Reference: eval/experiments/ocr-orientation/orient/geom.py and orient/stepa.py (_crop_box, deskew).
import PackageDescription

let package = Package(
    name: "ChoboOcrGeom",
    platforms: [.iOS("15.1"), .macOS("13.0")],
    products: [.library(name: "ChoboOcrGeom", targets: ["ChoboOcrGeom"])],
    targets: [
        .target(name: "ChoboOcrGeom", path: "Sources/ChoboOcrGeom", swiftSettings: [.unsafeFlags(["-O"])]),
        // geometry agreement with the Python reference (Fixtures/geom-ref.json, made by tools/geom_ref.py)
        .testTarget(name: "ChoboOcrGeomTests", dependencies: ["ChoboOcrGeom"], path: "Tests/ChoboOcrGeomTests",
                    resources: [.copy("Fixtures")]),
    ]
)

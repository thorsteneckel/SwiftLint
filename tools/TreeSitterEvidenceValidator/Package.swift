// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "TreeSitterEvidenceValidator",
    products: [.executable(name: "tree-sitter-evidence-validator", targets: ["TreeSitterEvidenceValidator"])],
    dependencies: [
        .package(url: "https://github.com/tree-sitter/tree-sitter.git", revision: "da6fe9beb4f7f67beb75914ca8e0d48ae48d6406"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-json.git", revision: "ee35a6ebefcef0c5c416c0d1ccec7370cfca5a24"),
    ],
    targets: [
        .executableTarget(name: "TreeSitterEvidenceValidator", dependencies: [
            .product(name: "TreeSitter", package: "tree-sitter"),
            .product(name: "TreeSitterJSON", package: "tree-sitter-json"),
        ]),
        .testTarget(name: "TreeSitterEvidenceValidatorTests", dependencies: ["TreeSitterEvidenceValidator"]),
    ]
)

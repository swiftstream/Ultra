// swift-tools-version:6.3
import PackageDescription

// LOCAL-ONLY SWITCH: this literal must be `false` in every commit and release.
// Set it to `true` only in an uncommitted local working tree when SwiftStream
// child packages should be resolved from relative sibling paths.
let isLocalDevelopment = false

var package = Package(
    name: "Ultra",
    platforms: [
        .macOS(.v10_15), .iOS(.v12), .tvOS(.v13),
    ],
    products: [
        // 🏰 Declarative native UI framework inspired by UIKit's mental model.
        .library(name: "Ultra", targets: ["Ultra"]),
        .library(name: "UltraTUI", targets: ["UltraTUI"]),
        // Structural direct-backend overlays. Product existence is not backend support certification.
        .library(name: "UltraQt", targets: ["UltraQt"]),
        .library(name: "UltraWin", targets: ["UltraWin"]),
    ],
    traits: [
        .trait(name: "UltraGTK"),
        .trait(name: "UltraQt"),
        .trait(name: "UltraTUI"),
    ],
    dependencies: [],
    targets: [
        .target(name: "UltraCore", dependencies: [], path: "Sources/Core"),
        .target(
            name: "UltraTUIRuntime",
            dependencies: ["UltraCore"],
            path: "Sources/TUIRuntime",
            resources: [.copy("Data")]
        ),
        .target(
            name: "UltraQtRuntime",
            dependencies: ["UltraCore"],
            path: "Sources/QtRuntime"
        ),
        .target(
            name: "UltraWinRuntime",
            dependencies: ["UltraCore"],
            path: "Sources/WinRuntime"
        ),
        .target(
            name: "Ultra",
            dependencies: [
                "UltraCore",
                .target(
                    name: "UltraTUIRuntime",
                    condition: .when(platforms: [.macOS, .linux], traits: ["UltraTUI"])
                ),
                .target(
                    name: "UltraQtRuntime",
                    condition: .when(platforms: [.linux], traits: ["UltraQt"])
                ),
                .target(
                    name: "UltraWinRuntime",
                    condition: .when(platforms: [.windows])
                ),
            ],
            path: "Sources/Kit",
            swiftSettings: [
                .define("ULTRA_GTK_BACKEND", .when(traits: ["UltraGTK"])),
                .define("ULTRA_QT_BACKEND", .when(traits: ["UltraQt"])),
                .define("ULTRA_TUI_REQUESTED", .when(traits: ["UltraTUI"])),
                .define(
                    "ULTRA_TUI_BACKEND",
                    .when(platforms: [.macOS, .linux], traits: ["UltraTUI"])
                ),
            ]
        ),
        .target(
            name: "UltraTUI",
            dependencies: [
                "Ultra",
                .target(
                    name: "UltraTUIRuntime",
                    condition: .when(platforms: [.macOS, .linux], traits: ["UltraTUI"])
                ),
            ],
            path: "Sources/TUI",
            swiftSettings: [
                .define("ULTRA_TUI_REQUESTED", .when(traits: ["UltraTUI"])),
                .define(
                    "ULTRA_TUI_BACKEND",
                    .when(platforms: [.macOS, .linux], traits: ["UltraTUI"])
                ),
            ]
        ),
        .target(
            name: "UltraQt",
            dependencies: ["Ultra", "UltraQtRuntime"],
            path: "Sources/Qt"
        ),
        .target(
            name: "UltraWin",
            dependencies: ["Ultra", "UltraWinRuntime"],
            path: "Sources/Win"
        ),
        .testTarget(
            name: "UltraTUIRuntimeTests",
            dependencies: ["UltraCore", "UltraTUIRuntime"],
            path: "Tests/TUIRuntimeTests"
        ),
        .testTarget(
            name: "UltraTests",
            dependencies: ["Ultra"],
            path: "Tests/UltraTests",
            exclude: [
                "PortableLayoutConstraintStoreTests.swift",
                "PortableLayoutSourceCompatibilityTests.swift",
                "TUILayoutIntegrationTests.swift",
                "TUIManifestSelectionTests.swift",
            ],
            swiftSettings: [
                .define("ULTRA_TUI_REQUESTED", .when(traits: ["UltraTUI"])),
                .define(
                    "ULTRA_TUI_BACKEND",
                    .when(platforms: [.macOS, .linux], traits: ["UltraTUI"])
                ),
                .define(
                    "ULTRA_GTK_TESTS",
                    .when(platforms: [.linux], traits: ["UltraGTK"])
                ),
            ]
        ),
        .testTarget(
            name: "UltraTUIIntegrationTests",
            dependencies: [
                "Ultra",
                .target(
                    name: "UltraTUIRuntime",
                    condition: .when(platforms: [.macOS, .linux], traits: ["UltraTUI"])
                ),
            ],
            path: "Tests/UltraTests",
            sources: [
                "PortableLayoutConstraintStoreTests.swift",
                "PortableLayoutSourceCompatibilityTests.swift",
                "TUILayoutIntegrationTests.swift",
                "TUIManifestSelectionTests.swift",
            ],
            swiftSettings: [
                .define("ULTRA_TUI_REQUESTED", .when(traits: ["UltraTUI"])),
                .define(
                    "ULTRA_TUI_BACKEND",
                    .when(platforms: [.macOS, .linux], traits: ["UltraTUI"])
                ),
            ]
        ),
    ]
)

#if os(Linux)
package.targets.append(
    .systemLibrary(
        name: "CQt6Widgets",
        path: "Sources/QtRuntimeBridge/Qt6WidgetsSystem",
        pkgConfig: "Qt6Widgets"
    )
)
package.targets.append(
    .target(
        name: "QtRuntimeBridge",
        dependencies: ["CQt6Widgets"],
        path: "Sources/QtRuntimeBridge/Bridge",
        publicHeadersPath: "include"
    )
)

if let ultraQtRuntime = package.targets.first(where: { $0.name == "UltraQtRuntime" }) {
    ultraQtRuntime.dependencies.append(
        .target(name: "QtRuntimeBridge", condition: .when(platforms: [.linux]))
    )
}

if isLocalDevelopment {
    package.dependencies.append(
        .package(name: "UltraGTK", path: "../UltraGTK")
    )
} else {
    package.dependencies.append(
        .package(
            url: "https://github.com/swiftstream/UltraGTK.git",
            exact: "3.0.0-alpha.17"
        )
    )
}

if let ultra = package.targets.first(where: { $0.name == "Ultra" }) {
    ultra.dependencies.append(
        .product(
            name: "UltraGTK",
            package: "UltraGTK",
            condition: .when(platforms: [.linux], traits: ["UltraGTK"])
        )
    )
}

if let ultraTests = package.targets.first(where: { $0.name == "UltraTests" }) {
    ultraTests.exclude.append("AppleReadinessTypographyLandingFixture.swift")
    ultraTests.dependencies.append(
        .product(
            name: "UltraGTK",
            package: "UltraGTK",
            condition: .when(platforms: [.linux], traits: ["UltraGTK"])
        )
    )
}

package.targets.append(
    .testTarget(
        name: "UltraQtIntegrationTests",
        dependencies: [
            "Ultra",
            .target(
                name: "UltraQtRuntime",
                condition: .when(platforms: [.linux], traits: ["UltraQt"])
            ),
            .target(
                name: "QtRuntimeBridge",
                condition: .when(platforms: [.linux], traits: ["UltraQt"])
            ),
        ],
        path: "Tests/QtIntegrationTests",
        swiftSettings: [
            .define("ULTRA_QT_TESTS", .when(platforms: [.linux], traits: ["UltraQt"]))
        ]
    )
)
#endif

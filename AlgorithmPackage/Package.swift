// swift-tools-version:5.9
import PackageDescription

// Builds the oref algorithm as a standalone, macOS-capable module
// so the algorithm test suite can run with `swift test`
//
// This is a "shadow" package: it compiles the *existing* files in
// place rather than owning its own copy, so there is exactly one
// copy of every source file and the Xcode app target keeps
// compiling the same ones. `Sources` and `OpenAPSSwiftTests` are
// symlinks back to Trio/Sources and TrioTests/OpenAPSSwiftTests.
//
// This lives in a subdirectory, not the repo root, because Xcode
// prefers a root Package.swift over Trio.xcworkspace when opening
// a folder — a root manifest makes `xed .` open the package and
// hides every app scheme.
//
// Usage:
//   swift test --package-path AlgorithmPackage
//   swift test --package-path AlgorithmPackage --filter IobGenerateTests

let algorithmModels = [
    "Autosens",
    "BGTargets",
    "BasalProfileEntry",
    "BloodGlucose",
    "CarbRatios",
    "CarbsEntry",
    "Determination",
    "IOBEntry",
    "InsulinSensitivities",
    "Override",
    "Preferences",
    "PumpHistoryEvent",
    "PumpSettings",
    "TDD",
    "TempBasal",
    "TempTarget",
    "TrioCustomOrefVariables"
].map { "Sources/Models/\($0).swift" }

let algorithmHelpers = [
    "ConvenienceExtensions",
    "Decimal+Extensions",
    "Formatters",
    "JSON",
    "Rounding",
    "String+Extensions",
    "TherapySettingsUtil",
    "TimeInterval+Convenience"
].map { "Sources/Helpers/\($0).swift" }

let package = Package(
    name: "TrioAlgorithm",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "Trio", targets: ["Trio"])
    ],
    targets: [
        .target(
            name: "Trio",
            // the package root, so the UKF files under GlucoseSmoothingCore can be listed too; `Sources` and
            // `GlucoseSmoothingCore` are symlinks back to Trio/Sources and GlucoseSmoothing/Sources/GlucoseSmoothingCore
            path: ".",
            exclude: ["OpenAPSSwiftTests", "Package.swift", "Sources/Localizations"],
            // OrefPipeline and the files after it are also compiled into the untethered watch
            sources: [
                "Sources/APS/OpenAPSSwift",
                "Sources/APS/Extensions/DecimalExtensions.swift",
                "Sources/APS/OpenAPS/OrefPipeline.swift",
                "Sources/Helpers/TempTargetCalculations.swift",
                "Sources/Models/DosingMode.swift",
                "Sources/Models/Preferences+DosingMode.swift",
                "Sources/Models/Untethered",
                "Sources/Models/WatchMessageKeys.swift",
                "Sources/Services/BolusCalculator/BolusCalculator.swift",
                "Sources/APS/GlucoseSmoothing.swift",
                // c335: the UKF that GlucoseSmoothing.swift uses; the app target compiles the same files (module
                // GlucoseSmoothingCore, no import), so the package does too
                "GlucoseSmoothingCore/GlucoseBucketing.swift",
                "GlucoseSmoothingCore/InMemoryGlucoseValue.swift",
                "GlucoseSmoothingCore/UnscentedKalmanFilter.swift",
                "Sources/APS/Storage/TDDCalculator.swift",
                "Sources/APS/Storage/ScheduledBasalInference.swift"
            ] + algorithmModels + algorithmHelpers,
            swiftSettings: [.define("TRIO_ALGORITHM_PACKAGE")]
        ),
        .testTarget(
            name: "OpenAPSSwiftTests",
            dependencies: ["Trio"],
            path: "OpenAPSSwiftTests",
            // goldens are read from disk via #filePath, not from the test bundle
            exclude: ["Parity/goldens"],
            resources: [.copy("json")],
            swiftSettings: [.define("TRIO_ALGORITHM_PACKAGE")]
        )
    ]
)

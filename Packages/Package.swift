// swift-tools-version: 6.4

import PackageDescription

// swiftformat:sort
let package = Package(
  name: "Packages",
  defaultLocalization: "en",
  platforms: [
    .iOS(.v26),
  ],
  products: [
    .singleTargetLibrary("Models"),
    .singleTargetLibrary("PadiddleCore"),
  ],
  dependencies: [
    .package(
      url: "https://github.com/apple/swift-algorithms",
      exact: "1.2.1"
    ),
    .package(
      url: "https://github.com/apple/swift-numerics",
      exact: "1.1.1"
    ),
    .package(
      url: "https://github.com/pointfreeco/swift-dependencies",
      branch: "clocks-2" // matches TCA26's requirement
    ),
    .package(
      url: "https://github.com/pointfreeco/swift-identified-collections",
      exact: "1.1.1"
    ),
    .package(
      url: "https://github.com/pointfreeco/swift-issue-reporting",
      exact: "2.1.2"
    ),
    .package(
      url: "https://github.com/pointfreeco/swift-snapshot-testing",
      exact: "1.19.7"
    ),
    .package(
      url: "https://github.com/pointfreeco/TCA26",
      branch: "main",
      traits: ["ComposableArchitecture1"]
    ),
  ],
  targets: [
    .target(
      name: "Models",
      dependencies: [
        .identifiedCollections,
        .utilities,
      ],
      resources: [
        .process("Resources"),
      ]
    ),
    .target(
      name: "PadiddleCore",
      dependencies: [
        .algorithms,
        .models,
        .tca,
        .utilities,
      ],
      resources: [
        .process("Resources"),
      ]
    ),
    .target(
      name: "Utilities",
      dependencies: [
        .tca,
      ]
    ),
    .testTarget(
      name: "ModelsTests",
      dependencies: [
        .models,
        .snapshotTesting,
      ]
    ),
    .testTarget(
      name: "PadiddleCoreTests",
      dependencies: [
        .dependenciesTestSupport,
        .inlineSnapshotTesting,
        .issueReportingTestSupport,
        .padiddleCore,
      ]
    ),
    .testTarget(
      name: "UtilitiesTests",
      dependencies: [
        .numerics,
        .utilities,
      ]
    ),
  ]
)

extension Product {
  static func singleTargetLibrary(
    _ name: String,
    type: Library.LibraryType? = nil
  ) -> Product {
    .library(name: name, type: type, targets: [name])
  }
}

// Internal
// swiftformat:sort
@MainActor
extension Target.Dependency {
  static let models: Self = "Models"
  static let padiddleCore: Self = "PadiddleCore"
  static let utilities: Self = "Utilities"
}

// External
// swiftformat:sort
@MainActor
extension Target.Dependency {
  static let algorithms: Self = .product(name: "Algorithms", package: "swift-algorithms")
  static let dependenciesTestSupport: Self = .product(name: "DependenciesTestSupport", package: "swift-dependencies")
  static let identifiedCollections: Self = .product(name: "IdentifiedCollections", package: "swift-identified-collections")
  static let inlineSnapshotTesting: Self = .product(name: "InlineSnapshotTesting", package: "swift-snapshot-testing")
  static let issueReportingTestSupport: Self = .product(name: "IssueReportingTestSupport", package: "swift-issue-reporting")
  static let numerics: Self = .product(name: "RealModule", package: "swift-numerics")
  static let snapshotTesting: Self = .product(name: "SnapshotTesting", package: "swift-snapshot-testing")
  static let tca: Self = .product(name: "ComposableArchitecture", package: "TCA26")
}

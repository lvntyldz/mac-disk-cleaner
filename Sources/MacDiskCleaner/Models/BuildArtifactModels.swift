import Foundation
import SwiftUI

/// A language/tool ecosystem that produces build output folders.
enum BuildEcosystem: String, CaseIterable, Identifiable, Sendable {
    case maven
    case gradle
    case ant
    case dotnet
    case swift
    case xcode
    case node
    case python
    case rust
    case flutter
    case elixir
    case scala
    case clojure
    case cmake
    case make
    case unity
    case haskell
    case intellij
    case unknown

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .maven: return "Java (Maven)"
        case .gradle: return "Gradle / Android"
        case .ant: return "Java (Ant)"
        case .dotnet: return ".NET"
        case .swift: return "Swift (SPM)"
        case .xcode: return "Xcode"
        case .node: return "Node.js / Web"
        case .python: return "Python"
        case .rust: return "Rust (Cargo)"
        case .flutter: return "Flutter / Dart"
        case .elixir: return "Elixir"
        case .scala: return "Scala (sbt)"
        case .clojure: return "Clojure"
        case .cmake: return "C/C++ (CMake)"
        case .make: return "C/C++ (Make)"
        case .unity: return "Unity"
        case .haskell: return "Haskell"
        case .intellij: return "IntelliJ"
        case .unknown: return "Build Output"
        }
    }

    var iconName: String {
        switch self {
        case .maven: return "cup.and.saucer.fill"
        case .gradle: return "gearshape.2.fill"
        case .ant: return "ant.fill"
        case .dotnet: return "square.stack.3d.up.fill"
        case .swift: return "swift"
        case .xcode: return "hammer.fill"
        case .node: return "shippingbox.fill"
        case .python: return "chevron.left.forwardslash.chevron.right"
        case .rust: return "gearshape.fill"
        case .flutter: return "wind"
        case .elixir: return "drop.fill"
        case .scala: return "cup.and.saucer"
        case .clojure: return "curlybraces"
        case .cmake: return "wrench.and.screwdriver.fill"
        case .make: return "wrench.fill"
        case .unity: return "cube.fill"
        case .haskell: return "function"
        case .intellij: return "cpu.fill"
        case .unknown: return "folder.fill"
        }
    }
}

/// How sure the scanner is that a folder really is a build output.
enum BuildVerification: String, Sendable {
    /// Marker file and/or content signature found — safe to preselect.
    case verified
    /// Name matches but evidence is weak — shown but not preselected.
    case likely

    var title: String {
        switch self {
        case .verified: return "Verified"
        case .likely: return "Likely"
        }
    }

    var symbolName: String {
        switch self {
        case .verified: return "checkmark.seal.fill"
        case .likely: return "questionmark.circle"
        }
    }

    var tintColor: Color {
        switch self {
        case .verified: return .green
        case .likely: return .gray
        }
    }
}

/// Which findings the Build Cleaner list shows.
enum BuildArtifactFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case verified
    case likely

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "All"
        case .verified: return "Verified"
        case .likely: return "Likely"
        }
    }
}

/// A single build output folder found inside a scanned projects folder.
struct BuildArtifact: Identifiable, Hashable, Sendable {
    let id: String
    let projectName: String
    let projectPath: String
    let ecosystem: BuildEcosystem
    let folderName: String
    let path: String
    let verification: BuildVerification
    /// Human readable evidence, e.g. "found pom.xml", "found maven-status".
    let matchedSignals: [String]
    var diskSize: Int64
    var itemCount: Int
    var isScanning: Bool
}

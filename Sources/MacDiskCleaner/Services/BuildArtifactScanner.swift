import Foundation

enum BuildArtifactScannerError: LocalizedError {
    case targetDoesNotExist(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .targetDoesNotExist(let path):
            return "Folder to scan was not found: \(path)"
        case .cancelled:
            return "Scan was cancelled."
        }
    }
}

/// A build output folder found during the walk, before size measurement.
struct DiscoveredBuildArtifact: Sendable {
    let path: String
    let projectPath: String
    let projectName: String
    let ecosystem: BuildEcosystem
    let folderName: String
    let verification: BuildVerification
    let matchedSignals: [String]
}

/// Finds compiled build output folders (`target/`, `build/`, `bin/`, `dist/`, `.build/` …)
/// inside a user-picked projects folder.
///
/// A folder is never reported on its name alone — `target`, `build`, `dist`, `bin` are
/// generic names and might hold anything. Every candidate is scored from three kinds
/// of evidence:
///   1. marker files in the parent folder (`pom.xml`, `Cargo.toml`, `*.csproj` …)
///   2. content signatures inside the candidate (`maven-status/`, `CACHEDIR.TAG` …)
///   3. a compiled-file density sample of its contents
/// plus a `.gitignore` cross-check, and a penalty when the candidate actually holds
/// source files. Density and `.gitignore` never qualify a candidate on their own:
/// without identity evidence (marker, signature, or a distinctive name) the folder
/// is skipped, so a bundled JRE's `bin/` is not mistaken for a .NET output.
/// Only candidates with enough evidence survive.
final class BuildArtifactScanner: @unchecked Sendable {
    private let lock = NSLock()
    private var isCancelled = false

    private let maxDepth = 12
    private let densitySampleLimit = 200
    private let densityMinFiles = 3
    private let densityThreshold = 0.7

    // Scoring. Verified folders are preselected in the UI, likely ones are only shown.
    private let markerScore = 2
    private let signatureScore = 3
    private let densityScore = 2
    private let gitignoreScore = 1
    private let sourcePenalty = 3
    private let verifiedThreshold = 4
    private let likelyThreshold = 2
    /// Bonus for an empty candidate next to a project marker: it is almost certainly a
    /// cleaned build output, and deleting an empty folder is harmless.
    private let emptyWithMarkerScore = 2

    // Never descend into these: VCS internals, dependency stores and virtualenvs are
    // not build outputs, and their package-internal `dist/` folders must not be reported.
    private static let prunedDirectoryNames: Set<String> = [
        ".git", ".hg", ".svn", ".trash", "__macosx",
        "node_modules", "pods", "vendor", "venv", ".venv", ".tox", ".nox"
    ]

    // App/bundle packages are not worth descending into.
    private static let prunedDirectorySuffixes: [String] = [
        ".app", ".framework", ".bundle", ".kext", ".xcassets", ".playground", ".vmwarevm"
    ]

    private static let sourceExtensions: Set<String> = [
        "swift", "java", "kt", "kts", "cs", "fs", "vb", "rs", "py", "js", "jsx", "ts", "tsx",
        "go", "c", "cc", "cpp", "cxx", "m", "mm", "h", "hpp", "rb", "php", "ex", "exs",
        "clj", "cljs", "scala", "sc", "dart", "lua", "pl", "r", "groovy", "sh"
    ]

    // MARK: - Rules

    private struct EcosystemRule {
        let ecosystem: BuildEcosystem
        /// Folder names that may hold build output. Lowercased; supports "*" globs ("cmake-build-*", "*.egg-info").
        let dirNames: [String]
        /// Files in the parent folder that mark a project of this ecosystem. Lowercased; supports globs and subpaths.
        let parentMarkers: [String]
        /// Entries inside the candidate that only a real build output has. Lowercased; supports globs and subpaths.
        let strongSignatures: [String]
        /// File extensions that count as compiled artifacts in the density sample.
        let compiledExtensions: Set<String>
        /// Baseline score for names that are already meaningful on their own:
        /// 2 = distinctive (".build", ".next"), 4 = the name IS the signature ("__pycache__", "*.egg-info").
        let nameScore: Int

        init(
            ecosystem: BuildEcosystem,
            dirNames: [String],
            parentMarkers: [String],
            strongSignatures: [String],
            compiledExtensions: Set<String>,
            nameScore: Int = 0
        ) {
            self.ecosystem = ecosystem
            self.dirNames = dirNames.map { $0.lowercased() }
            self.parentMarkers = parentMarkers.map { $0.lowercased() }
            self.strongSignatures = strongSignatures.map { $0.lowercased() }
            self.compiledExtensions = compiledExtensions
            self.nameScore = nameScore
        }
    }

    // Note: Go deliberately has no rule — `go build` writes binaries next to the sources
    // or to GOBIN, there is no standard per-project build output folder.
    private static let rules: [EcosystemRule] = [
        // Rust: Cargo writes CACHEDIR.TAG into every target dir it creates.
        EcosystemRule(
            ecosystem: .rust,
            dirNames: ["target"],
            parentMarkers: ["cargo.toml"],
            strongSignatures: ["cachedir.tag", ".fingerprint", "incremental", "debug", "release"],
            compiledExtensions: ["rlib", "rmeta"]
        ),
        // Java (Maven)
        EcosystemRule(
            ecosystem: .maven,
            dirNames: ["target"],
            parentMarkers: ["pom.xml"],
            strongSignatures: ["maven-status", "maven-archiver", "generated-sources", "surefire-reports", "classes", "test-classes"],
            compiledExtensions: ["class", "jar", "war", "ear"]
        ),
        // Scala (sbt)
        EcosystemRule(
            ecosystem: .scala,
            dirNames: ["target"],
            parentMarkers: ["build.sbt"],
            strongSignatures: ["scala-*", "streams", "global-logging"],
            compiledExtensions: ["class", "jar"]
        ),
        // Clojure (Leiningen / boot)
        EcosystemRule(
            ecosystem: .clojure,
            dirNames: ["target"],
            parentMarkers: ["project.clj", "build.boot", "deps.edn"],
            strongSignatures: ["stale", "classes"],
            compiledExtensions: ["class", "jar"]
        ),
        // Gradle / Android
        EcosystemRule(
            ecosystem: .gradle,
            dirNames: ["build"],
            parentMarkers: ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts", "gradlew"],
            strongSignatures: ["libs", "test-results", "reports", "outputs", "intermediates", "kotlin", "generated"],
            compiledExtensions: ["class", "jar", "apk", "aab", "dex", "kotlin_module"]
        ),
        // Project-local Gradle metadata (the global ~/.gradle cache is a Clean Up target already).
        EcosystemRule(
            ecosystem: .gradle,
            dirNames: [".gradle"],
            parentMarkers: ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts", "gradlew"],
            strongSignatures: ["buildoutputcleanup", "executionhistory", "filehashes"],
            compiledExtensions: [],
            nameScore: 2
        ),
        // Java (Ant): the output has no metadata of its own, so marker + density carry the score.
        EcosystemRule(
            ecosystem: .ant,
            dirNames: ["build", "dist"],
            parentMarkers: ["build.xml"],
            strongSignatures: [],
            compiledExtensions: ["class", "jar", "war", "ear"]
        ),
        // .NET
        EcosystemRule(
            ecosystem: .dotnet,
            dirNames: ["bin", "obj"],
            parentMarkers: ["*.csproj", "*.fsproj", "*.vbproj", "*.sln", "global.json"],
            strongSignatures: [
                "project.assets.json", "*.nuget.g.props", "*.nuget.g.targets", "*.assemblyinfo.cs",
                "*.deps.json", "*.runtimeconfig.json", "debug", "release", "ref", "refint"
            ],
            compiledExtensions: ["dll", "pdb", "exe", "nupkg"]
        ),
        // Swift Package Manager
        EcosystemRule(
            ecosystem: .swift,
            dirNames: [".build"],
            parentMarkers: ["package.swift"],
            strongSignatures: ["workspace-state.json", "description.json", "repositories", "checkouts", "modules"],
            compiledExtensions: ["o", "swiftmodule", "swiftdeps"],
            nameScore: 2
        ),
        // Xcode project-local build folder (the global DerivedData is a Clean Up target already).
        EcosystemRule(
            ecosystem: .xcode,
            dirNames: ["build"],
            parentMarkers: ["*.xcodeproj", "*.xcworkspace"],
            strongSignatures: ["*.build", "debug", "release", "debug-*", "release-*"],
            compiledExtensions: ["o", "dia", "app", "appex", "framework", "dsym"]
        ),
        // Next.js
        EcosystemRule(
            ecosystem: .node,
            dirNames: [".next"],
            parentMarkers: ["package.json"],
            strongSignatures: ["build_id", "build-manifest.json", "server", "static"],
            compiledExtensions: [],
            nameScore: 2
        ),
        // Nuxt
        EcosystemRule(
            ecosystem: .node,
            dirNames: [".nuxt", ".output"],
            parentMarkers: ["package.json", "nuxt.config.ts", "nuxt.config.js"],
            strongSignatures: ["dist", "nitro.json", "server", "public"],
            compiledExtensions: [],
            nameScore: 2
        ),
        // SvelteKit
        EcosystemRule(
            ecosystem: .node,
            dirNames: [".svelte-kit"],
            parentMarkers: ["package.json", "svelte.config.js", "svelte.config.ts"],
            strongSignatures: ["output", "generated"],
            compiledExtensions: [],
            nameScore: 2
        ),
        // Turbo / Parcel / Vite caches
        EcosystemRule(
            ecosystem: .node,
            dirNames: [".turbo", ".parcel-cache", ".vite"],
            parentMarkers: ["package.json"],
            strongSignatures: ["cache"],
            compiledExtensions: [],
            nameScore: 2
        ),
        // Generic frontend output (tsc, Vite, webpack …)
        EcosystemRule(
            ecosystem: .node,
            dirNames: ["dist", "out"],
            parentMarkers: ["package.json"],
            strongSignatures: [],
            compiledExtensions: ["js", "mjs", "cjs", "map", "css", "html", "wasm"]
        ),
        // Create React App style build/
        EcosystemRule(
            ecosystem: .node,
            dirNames: ["build"],
            parentMarkers: ["package.json"],
            strongSignatures: ["asset-manifest.json", "static"],
            compiledExtensions: ["js", "mjs", "cjs", "map", "css", "html"]
        ),
        // Python bytecode caches and packaging metadata: the name is the signature.
        EcosystemRule(
            ecosystem: .python,
            dirNames: ["__pycache__", "*.egg-info", ".mypy_cache", ".pytest_cache", ".ruff_cache", ".hypothesis"],
            parentMarkers: [],
            strongSignatures: ["pkg-info", "sources.txt"],
            compiledExtensions: ["pyc", "pyo"],
            nameScore: 4
        ),
        // Python packaging output
        EcosystemRule(
            ecosystem: .python,
            dirNames: ["build", "dist"],
            parentMarkers: ["pyproject.toml", "setup.py", "setup.cfg", "requirements.txt", "pipfile"],
            strongSignatures: ["bdist.*", "lib.*"],
            compiledExtensions: ["whl", "egg", "pyc"]
        ),
        // Flutter / Dart
        EcosystemRule(
            ecosystem: .flutter,
            dirNames: [".dart_tool"],
            parentMarkers: ["pubspec.yaml"],
            strongSignatures: ["package_config.json"],
            compiledExtensions: [],
            nameScore: 2
        ),
        EcosystemRule(
            ecosystem: .flutter,
            dirNames: ["build"],
            parentMarkers: ["pubspec.yaml"],
            strongSignatures: ["flutter_assets", "app", "web", "macos", "ios", "android"],
            compiledExtensions: ["dill"]
        ),
        // Elixir (the `deps` folder is vendored source, not build output, so it is not listed).
        EcosystemRule(
            ecosystem: .elixir,
            dirNames: ["_build"],
            parentMarkers: ["mix.exs"],
            strongSignatures: ["dev", "test", "prod"],
            compiledExtensions: ["beam"],
            nameScore: 2
        ),
        // CMake (CLion style cmake-build-* folders always hold CMakeCache.txt)
        EcosystemRule(
            ecosystem: .cmake,
            dirNames: ["cmake-build-*"],
            parentMarkers: ["cmakelists.txt"],
            strongSignatures: ["cmakecache.txt", "cmakefiles"],
            compiledExtensions: ["o", "obj", "a", "so", "dylib"],
            nameScore: 2
        ),
        // CMake (manual build dir)
        EcosystemRule(
            ecosystem: .cmake,
            dirNames: ["build"],
            parentMarkers: ["cmakelists.txt"],
            strongSignatures: ["cmakecache.txt", "cmakefiles", "cmake_install.cmake"],
            compiledExtensions: ["o", "obj", "a", "so", "dylib"]
        ),
        // Make-based C/C++
        EcosystemRule(
            ecosystem: .make,
            dirNames: ["build", "out", "bin", "obj"],
            parentMarkers: ["makefile", "gnumakefile", "configure", "makefile.am"],
            strongSignatures: [],
            compiledExtensions: ["o", "obj", "a", "so", "dylib"]
        ),
        // Unity
        EcosystemRule(
            ecosystem: .unity,
            dirNames: ["library", "temp", "obj", "logs", "build", "builds"],
            parentMarkers: ["projectsettings/projectversion.txt", "packages/manifest.json"],
            strongSignatures: ["artifactdb", "scriptassemblies", "packagecache"],
            compiledExtensions: []
        ),
        // Haskell
        EcosystemRule(
            ecosystem: .haskell,
            dirNames: ["dist-newstyle", ".stack-work"],
            parentMarkers: ["cabal.project", "*.cabal", "stack.yaml"],
            strongSignatures: ["cache", "build", "dist", "install"],
            compiledExtensions: [],
            nameScore: 4
        ),
        // IntelliJ output folders
        EcosystemRule(
            ecosystem: .intellij,
            dirNames: ["out", "production"],
            parentMarkers: ["*.iml", ".idea"],
            strongSignatures: ["production", "test", "generated"],
            compiledExtensions: ["class"]
        )
    ]

    // MARK: - Cancellation

    func cancelActiveScan() {
        lock.withLock { isCancelled = true }
    }

    private func isScanCancelled() -> Bool {
        lock.withLock { isCancelled }
    }

    // MARK: - Scan

    private struct ScanState {
        var results: [DiscoveredBuildArtifact] = []
        var gitignoreCache: [String: Set<String>] = [:]
        var scannedDirectories = 0
    }

    func scanForBuildArtifacts(
        at rawPath: String,
        onProgress: (@Sendable (String) -> Void)? = nil
    ) async throws -> [DiscoveredBuildArtifact] {
        let path = (rawPath as NSString).expandingTildeInPath
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else {
            throw BuildArtifactScannerError.targetDoesNotExist(path)
        }

        lock.withLock { isCancelled = false }

        return try await withTaskCancellationHandler {
            try await Task.detached(priority: .userInitiated) { [self] in
                var state = ScanState()
                let rootURL = URL(fileURLWithPath: path, isDirectory: true)
                let rootVolume = (try? rootURL.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
                try scanDirectory(at: rootURL, depth: 0, rootVolume: rootVolume, state: &state, onProgress: onProgress)
                return state.results
            }.value
        } onCancel: {
            self.cancelActiveScan()
        }
    }

    private func scanDirectory(
        at dirURL: URL,
        depth: Int,
        rootVolume: NSObject?,
        state: inout ScanState,
        onProgress: (@Sendable (String) -> Void)?
    ) throws {
        if isScanCancelled() { throw BuildArtifactScannerError.cancelled }
        guard depth <= maxDepth else { return }

        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .volumeIdentifierKey]
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: dirURL,
            includingPropertiesForKeys: Array(keys),
            options: []
        ) else {
            return
        }

        state.scannedDirectories += 1
        if state.scannedDirectories % 40 == 0 {
            onProgress?(dirURL.lastPathComponent)
        }

        var subdirectories: [(url: URL, name: String, sameVolume: Bool)] = []
        var entryNamesLowercased: Set<String> = []
        entryNamesLowercased.reserveCapacity(entries.count)

        for entryURL in entries {
            entryNamesLowercased.insert(entryURL.lastPathComponent.lowercased())
            guard let values = try? entryURL.resourceValues(forKeys: keys) else { continue }
            // Symbolic links are never followed, so a link can neither hide a bigger
            // folder nor make us scan outside the picked folder.
            guard values.isDirectory == true, values.isSymbolicLink != true else { continue }
            var sameVolume = true
            if let rootVolume, let entryVolume = values.volumeIdentifier as? NSObject {
                sameVolume = rootVolume.isEqual(entryVolume)
            }
            subdirectories.append((entryURL, entryURL.lastPathComponent, sameVolume))
        }

        for child in subdirectories {
            if isScanCancelled() { throw BuildArtifactScannerError.cancelled }

            // A verified build output is a leaf: real build folders never contain projects.
            if let artifact = evaluateCandidate(
                childURL: child.url,
                childName: child.name,
                parentURL: dirURL,
                parentEntryNamesLowercased: entryNamesLowercased,
                gitignoreCache: &state.gitignoreCache
            ) {
                state.results.append(artifact)
                continue
            }

            let lowercasedName = child.name.lowercased()
            if Self.prunedDirectoryNames.contains(lowercasedName) { continue }
            // Hidden folders that are not a known build output are not interesting.
            if child.name.hasPrefix(".") { continue }
            if Self.prunedDirectorySuffixes.contains(where: { lowercasedName.hasSuffix($0) }) { continue }
            if !child.sameVolume { continue }
            // Never walk into locked places (keychains, iCloud Drive, system folders …).
            if SafetyAdvisor.assess(path: child.url.path).level == .protected { continue }

            try scanDirectory(at: child.url, depth: depth + 1, rootVolume: rootVolume, state: &state, onProgress: onProgress)
        }
    }

    // MARK: - Candidate verification

    private func evaluateCandidate(
        childURL: URL,
        childName: String,
        parentURL: URL,
        parentEntryNamesLowercased: Set<String>,
        gitignoreCache: inout [String: Set<String>]
    ) -> DiscoveredBuildArtifact? {
        let matchingRules = Self.rules.filter { rule in
            rule.dirNames.contains { Self.globMatch($0, childName) }
        }
        guard !matchingRules.isEmpty else { return nil }

        let path = childURL.path
        // Never offer a locked folder for deletion, whatever the name says.
        guard SafetyAdvisor.assess(path: path).level != .protected else { return nil }

        // Empty folders are kept in the game: with a project marker next to them they
        // are almost certainly a cleaned build output, and deleting them is harmless.
        // Without a marker they score nothing and are discarded anyway.
        let childEntries = (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
        let childNamesLowercased = Set(childEntries.map { $0.lowercased() })

        var best: (rule: EcosystemRule, score: Int, signals: [String])?

        for rule in matchingRules {
            var score = rule.nameScore
            var signals: [String] = []
            if rule.nameScore > 0 {
                signals.append("distinctive folder name")
            }

            let markerHit = rule.parentMarkers.first { marker in
                Self.entryExists(marker, inDirectory: parentURL, entryNamesLowercased: parentEntryNamesLowercased)
            }
            if let markerHit {
                score += markerScore
                signals.append("found \(markerHit)")
            }

            let signatureHit = rule.strongSignatures.first { signature in
                Self.entryExists(signature, inDirectory: childURL, entryNamesLowercased: childNamesLowercased)
            }
            if let signatureHit {
                score += signatureScore
                signals.append("found \(signatureHit)")
            }

            if childEntries.isEmpty && markerHit != nil {
                score += emptyWithMarkerScore
                signals.append("empty folder")
            }

            let sample = sampleContents(of: childURL, compiledExtensions: rule.compiledExtensions)
            if !rule.compiledExtensions.isEmpty, sample.totalFiles >= densityMinFiles {
                let ratio = Double(sample.compiledCount) / Double(sample.totalFiles)
                if ratio >= densityThreshold {
                    score += densityScore
                    signals.append("\(Int((ratio * 100).rounded()))% compiled files")
                }
            }

            // A folder full of source files with no other evidence is a project folder,
            // not a build output. When a marker or signature did match, source-looking
            // entries are normal (e.g. *.AssemblyInfo.cs inside .NET obj/).
            if markerHit == nil && signatureHit == nil && sample.topLevelSourceCount > 0 {
                score -= sourcePenalty
            }

            if gitignoreLists(parentPath: parentURL.path, folderName: childName, cache: &gitignoreCache) {
                score += gitignoreScore
                signals.append("listed in .gitignore")
            }

            // Density and .gitignore only boost a candidate that already carries
            // identity evidence (a marker, a signature, or a distinctive name).
            // Without one, any generic folder full of binaries — a bundled JRE's
            // bin/, an IDE's tool directories — would pass on density alone.
            let hasIdentityEvidence = markerHit != nil || signatureHit != nil || rule.nameScore > 0
            guard hasIdentityEvidence else { continue }

            if best == nil || score > best!.score {
                best = (rule, score, signals)
            }
        }

        guard let best else { return nil }
        let verification: BuildVerification
        if best.score >= verifiedThreshold {
            verification = .verified
        } else if best.score >= likelyThreshold {
            verification = .likely
        } else {
            return nil
        }

        return DiscoveredBuildArtifact(
            path: path,
            projectPath: parentURL.path,
            projectName: parentURL.lastPathComponent,
            ecosystem: best.rule.ecosystem,
            folderName: childName,
            verification: verification,
            matchedSignals: best.signals
        )
    }

    /// Checks a marker/signature against one directory's entries. Plain names and globs
    /// match the entries directly; patterns containing "/" are treated as subpaths.
    private static func entryExists(_ pattern: String, inDirectory dirURL: URL, entryNamesLowercased: Set<String>) -> Bool {
        if pattern.contains("/") {
            return FileManager.default.fileExists(atPath: dirURL.appendingPathComponent(pattern).path)
        }
        if pattern.contains("*") {
            return entryNamesLowercased.contains { globMatch(pattern, $0) }
        }
        return entryNamesLowercased.contains(pattern)
    }

    // MARK: - Content sampling

    private struct ContentSample {
        var totalFiles = 0
        var compiledCount = 0
        var topLevelSourceCount = 0
    }

    /// Samples up to `densitySampleLimit` files within two levels of the candidate to
    /// measure how much of it looks like compiled output, and whether the top level
    /// holds source files (a strong sign it is a project folder instead).
    private func sampleContents(of url: URL, compiledExtensions: Set<String>) -> ContentSample {
        var sample = ContentSample()
        var queue: [(url: URL, depth: Int)] = [(url, 0)]
        let fm = FileManager.default

        while let (current, depth) = queue.popLast() {
            if isScanCancelled() { return sample }
            guard let names = try? fm.contentsOfDirectory(atPath: current.path) else { continue }
            for name in names {
                if sample.totalFiles >= densitySampleLimit { return sample }
                let childPath = current.appendingPathComponent(name).path
                guard let attributes = try? fm.attributesOfItem(atPath: childPath),
                      let type = attributes[.type] as? FileAttributeType else { continue }
                if type == .typeDirectory {
                    if depth < 2 && !name.hasPrefix(".") {
                        queue.append((URL(fileURLWithPath: childPath), depth + 1))
                    }
                } else if type == .typeRegular {
                    sample.totalFiles += 1
                    let ext = (name as NSString).pathExtension.lowercased()
                    if compiledExtensions.contains(ext) {
                        sample.compiledCount += 1
                    }
                    if depth == 0 && Self.sourceExtensions.contains(ext) {
                        sample.topLevelSourceCount += 1
                    }
                }
            }
        }
        return sample
    }

    // MARK: - .gitignore

    /// Build outputs are almost always gitignored, so a `.gitignore` entry naming the
    /// candidate is weak positive evidence.
    private func gitignoreLists(parentPath: String, folderName: String, cache: inout [String: Set<String>]) -> Bool {
        let entries: Set<String>
        if let cached = cache[parentPath] {
            entries = cached
        } else {
            var parsed = Set<String>()
            let gitignorePath = (parentPath as NSString).appendingPathComponent(".gitignore")
            if let content = try? String(contentsOfFile: gitignorePath, encoding: .utf8) {
                for line in content.components(separatedBy: .newlines) {
                    var trimmed = line.trimmingCharacters(in: .whitespaces)
                    if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix("!") { continue }
                    if trimmed.hasPrefix("/") { trimmed.removeFirst() }
                    if trimmed.hasSuffix("/") { trimmed.removeLast() }
                    parsed.insert(trimmed.lowercased())
                }
            }
            cache[parentPath] = parsed
            entries = parsed
        }

        let lowercasedName = folderName.lowercased()
        if entries.contains(lowercasedName) { return true }
        // Entries like "**/target" or "*.egg-info".
        return entries.contains { $0.contains("*") && Self.globMatch($0, lowercasedName) }
    }

    // MARK: - Glob matching

    /// Minimal case-insensitive glob: only "*" wildcards, matching any run of characters.
    static func globMatch(_ pattern: String, _ value: String) -> Bool {
        let pattern = pattern.lowercased()
        let value = value.lowercased()
        guard pattern.contains("*") else { return pattern == value }

        let parts = pattern.components(separatedBy: "*").filter { !$0.isEmpty }
        guard !parts.isEmpty else { return true }

        var searchStart = value.startIndex
        for (index, part) in parts.enumerated() {
            guard let range = value.range(of: part, range: searchStart..<value.endIndex) else { return false }
            // A leading literal must be a prefix unless the pattern starts with "*".
            if index == 0 && !pattern.hasPrefix("*") && range.lowerBound != value.startIndex {
                return false
            }
            searchStart = range.upperBound
        }
        // A trailing literal must be a suffix unless the pattern ends with "*".
        if !pattern.hasSuffix("*"), let last = parts.last, !value.hasSuffix(last) {
            return false
        }
        return true
    }
}

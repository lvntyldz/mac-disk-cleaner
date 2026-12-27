import AppKit
import Foundation
import SwiftUI

enum SidebarSection: String, CaseIterable, Identifiable {
    case quickClean
    case buildArtifacts
    case explorer
    case autoClean
    case history

    var id: String { rawValue }

    var title: String {
        switch self {
        case .quickClean:
            return "Clean Up"
        case .buildArtifacts:
            return "Build Cleaner"
        case .explorer:
            return "Explore Disk"
        case .autoClean:
            return "Schedules"
        case .history:
            return "History"
        }
    }

    var icon: String {
        switch self {
        case .quickClean:
            return "sparkles"
        case .buildArtifacts:
            return "hammer.circle"
        case .explorer:
            return "magnifyingglass"
        case .autoClean:
            return "calendar.badge.clock"
        case .history:
            return "clock.arrow.circlepath"
        }
    }
}

enum ExplorerLayoutMode: String, CaseIterable, Identifiable {
    case list
    case map

    var id: String { rawValue }

    var title: String {
        switch self {
        case .list:
            return "List"
        case .map:
            return "Map"
        }
    }
}

@MainActor
final class AppViewModel: ObservableObject {
    @Published var selectedSection: SidebarSection = .quickClean
    @Published var explorerLayout: ExplorerLayoutMode = .list

    @Published var volumeStatus: VolumeStatus = DiskCleanupService.currentVolumeStatus()
    @Published var ncduBinaryPath: String? = NcduScanner.resolveBinaryPath()
    @Published var isInstallingNcdu = false
    @Published var ncduInstallStatusText: String = ""
    @Published var launchAtLoginEnabled: Bool = LaunchAtLoginService.isEnabled

    @Published var developerTargets: [DeveloperTargetResult] = []
    @Published var isScanningDeveloperTargets = false
    @Published var selectedDeveloperTargetIDs: Set<String> = []

    @Published var buildScanRootPath: String?
    @Published var buildArtifacts: [BuildArtifact] = []
    @Published var isScanningBuildArtifacts = false
    @Published var buildScanProgressText: String = ""
    @Published var buildScanMeasuredCount = 0
    @Published var selectedBuildArtifactIDs: Set<String> = []
    @Published var buildArtifactFilter: BuildArtifactFilter = .all
    /// nil = show every ecosystem.
    @Published var buildEcosystemFilter: BuildEcosystem?

    @Published var scannedRootNode: DiskNode?
    @Published var currentDirectoryPath: String = NSHomeDirectory()
    @Published var isScanningExplorer = false
    @Published var explorerProgressText: String = ""
    @Published var explorerSearchQuery: String = ""
    @Published var safetyFilter: SafetyLevel? = nil
    @Published var focusedNode: DiskNode?
    @Published var basketItems: [String: DiskNode] = [:]

    @Published var cleanupHistory: [CleanupRecord] = [] {
        didSet { CleanupHistoryStore.save(cleanupHistory) }
    }
    @Published var totalSessionFreedBytes: Int64 = 0

    @Published var autoCleanRules: [AutoCleanRule] = []
    @Published var autoCleanFolderSizes: [UUID: Int64] = [:]
    @Published var isRefreshingAutoCleanSizes = false

    @Published var alertTitle: String = ""
    @Published var alertMessage: String = ""
    @Published var isShowingAlert = false

    private let explorerScanner = NcduScanner()
    private var explorerScanTask: Task<Void, Never>?
    private let buildArtifactScanner = BuildArtifactScanner()
    private var buildScanTask: Task<Void, Never>?
    private var autoCleanSchedulerTimer: Timer?

    init() {
        LaunchAtLoginService.ensureDefaultEnabledOnFirstRun()
        launchAtLoginEnabled = LaunchAtLoginService.isEnabled
        autoCleanRules = AutoCleanStore.loadRules()
        cleanupHistory = CleanupHistoryStore.load()
        totalSessionFreedBytes = cleanupHistory.reduce(0) { $0 + $1.freedBytes }
        setupInitialDeveloperTargets()
        DiskNotificationService.shared.configureAndNotifyOnStartup(status: volumeStatus)
        startAutoCleanScheduler()
        UpdateService.shared.start { [weak self] in
            guard let self else { return false }
            return self.isScanningExplorer || self.isScanningDeveloperTargets
                || self.isScanningBuildArtifacts
                || self.isInstallingNcdu || self.isRefreshingAutoCleanSizes
        }
        Task {
            if self.ncduBinaryPath == nil {
                await self.installNcduIfNeeded(silentFailure: true)
            }
            await self.refreshDeveloperTargets()
            await self.refreshAutoCleanFolderSizes()
            await self.evaluateDueAutoCleanRules()
        }
    }

    func installNcduIfNeeded(silentFailure: Bool = false) async {
        if let existing = NcduScanner.resolveBinaryPath() {
            ncduBinaryPath = existing
            return
        }
        guard !isInstallingNcdu else { return }

        isInstallingNcdu = true
        ncduInstallStatusText = "Preparing ncdu..."

        do {
            let installedPath = try await NcduInstallerService.installNcdu { [weak self] status in
                Task { @MainActor [weak self] in
                    self?.ncduInstallStatusText = status
                }
            }
            ncduBinaryPath = installedPath
            ncduInstallStatusText = ""
            isInstallingNcdu = false
        } catch {
            isInstallingNcdu = false
            ncduInstallStatusText = ""
            ncduBinaryPath = NcduScanner.resolveBinaryPath()
            if !silentFailure {
                showAlert(title: "ncdu Setup Info", message: error.localizedDescription)
            }
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LaunchAtLoginService.setEnabled(enabled)
            launchAtLoginEnabled = LaunchAtLoginService.isEnabled
        } catch {
            launchAtLoginEnabled = LaunchAtLoginService.isEnabled
            showAlert(title: "Launch at Login Error", message: error.localizedDescription)
        }
    }

    func sendTestDiskNotification() {
        refreshVolumeStatus()
        DiskNotificationService.shared.sendManualTestNotification(status: volumeStatus)
    }

    var safeReclaimableDeveloperBytes: Int64 {
        developerTargets
            .filter { $0.exists && $0.assessment.level == .safe && !$0.isCommandOnly }
            .reduce(0) { $0 + $1.diskSize }
    }

    var selectedDeveloperBytes: Int64 {
        developerTargets
            .filter { selectedDeveloperTargetIDs.contains($0.id) && $0.exists }
            .reduce(0) { $0 + $1.diskSize }
    }

    var basketTotalBytes: Int64 {
        basketItems.values.reduce(0) { $0 + $1.effectiveSize }
    }

    var currentNode: DiskNode? {
        guard let root = scannedRootNode else { return nil }
        return findNode(in: root, matchingPath: currentDirectoryPath) ?? root
    }

    var breadcrumbNodes: [DiskNode] {
        guard let root = scannedRootNode else { return [] }
        var chain: [DiskNode] = [root]
        guard currentDirectoryPath != root.path,
              currentDirectoryPath.hasPrefix(root.path) else {
            return chain
        }

        let suffix = root.path == "/"
            ? String(currentDirectoryPath.dropFirst())
            : String(currentDirectoryPath.dropFirst(root.path.count + 1))

        var cursor = root
        for part in suffix.split(separator: "/").map(String.init) {
            if let next = cursor.children.first(where: { $0.name == part }) {
                chain.append(next)
                cursor = next
            } else {
                break
            }
        }
        return chain
    }

    var displayedChildren: [DiskNode] {
        guard let current = currentNode else { return [] }
        return current.children.filter { child in
            let matchesQuery = explorerSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || child.name.localizedCaseInsensitiveContains(explorerSearchQuery)
            let matchesFilter: Bool
            if let safetyFilter {
                matchesFilter = SafetyAdvisor.assess(path: child.path).level == safetyFilter
            } else {
                matchesFilter = true
            }
            return matchesQuery && matchesFilter
        }
    }

    func refreshVolumeStatus() {
        volumeStatus = DiskCleanupService.currentVolumeStatus()
        ncduBinaryPath = NcduScanner.resolveBinaryPath()
    }

    func setupInitialDeveloperTargets() {
        let home = NSHomeDirectory()
        let definitions: [(String, String, String, String)] = [
            ("Xcode DerivedData", "Temporary build output and indexes", "\(home)/Library/Developer/Xcode/DerivedData", "hammer.fill"),
            ("JetBrains Caches", "WebStorm, IntelliJ, PyCharm indexes and caches", "\(home)/Library/Caches/JetBrains", "cpu.fill"),
            ("Claude Local VM (claudevm)", "Cowork Linux virtual machine image (rootfs.img)", "\(home)/Library/Application Support/Claude/vm_bundles", "desktopcomputer"),
            ("Xcode iOS DeviceSupport", "Device debug symbols", "\(home)/Library/Developer/Xcode/iOS DeviceSupport", "iphone"),
            ("iOS Simulator Cache", "CoreSimulator temporary cache files", "\(home)/Library/Developer/CoreSimulator/Caches", "ipad.and.iphone"),
            ("npm Package Cache", "Downloaded npm package archives (_cacache)", "\(home)/.npm/_cacache", "shippingbox.fill"),
            ("Yarn Package Cache", "Yarn global package cache", "\(home)/.yarn/cache", "archivebox.fill"),
            ("pnpm Cache", "pnpm package store cache", "\(home)/Library/Caches/pnpm", "cube.box.fill"),
            ("Homebrew Cache", "Downloaded install packages (.bottle/.dmg)", "\(home)/Library/Caches/Homebrew", "mug.fill"),
            ("Gradle Cache", "Java/Kotlin/Android build cache", "\(home)/.gradle/caches", "gearshape.2.fill"),
            ("CocoaPods Cache", "iOS Pod package caches", "\(home)/Library/Caches/CocoaPods", "puzzlepiece.extension.fill"),
            ("Xcode Archives", ".xcarchive packages made for distribution", "\(home)/Library/Developer/Xcode/Archives", "tray.full.fill"),
            ("Docker Virtual Disk", "Docker Desktop container and image space", "\(home)/Library/Containers/com.docker.docker", "server.rack")
        ]

        // macOS protects these folders, and deleting them would reset the app.
        // They are cleaned with the app's own command instead.
        let cleanCommands: [String: String] = [
            "\(home)/Library/Containers/com.docker.docker": "docker system prune -a"
        ]

        developerTargets = definitions.map { title, subtitle, path, icon in
            let exists = FileManager.default.fileExists(atPath: path)
            return DeveloperTargetResult(
                id: path,
                title: title,
                subtitle: subtitle,
                path: path,
                iconName: icon,
                assessment: SafetyAdvisor.assess(path: path),
                exists: exists,
                diskSize: 0,
                itemCount: 0,
                isScanning: false,
                cleanCommand: cleanCommands[path]
            )
        }
        syncScheduledDeveloperTargets()
    }

    /// Puts the folders from Schedules into the Clean Up list, so they can be cleaned by hand
    /// without waiting. Folders that are already in the built-in list are not added twice.
    func syncScheduledDeveloperTargets() {
        let builtIn = developerTargets.filter { !$0.isScheduledFolder }
        let builtInPaths = Set(builtIn.map { SafetyAdvisor.canonicalPath($0.path) })
        let existing = Dictionary(
            developerTargets.filter(\.isScheduledFolder).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var scheduled: [DeveloperTargetResult] = []
        var seen = builtInPaths
        for rule in autoCleanRules {
            let path = SafetyAdvisor.canonicalPath(rule.path)
            guard !seen.contains(path), SafetyAdvisor.canSchedule(path: path) else { continue }
            seen.insert(path)

            let home = NSHomeDirectory()
            let shortPath = path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
            let state = rule.isEnabled ? rule.interval.title : "Paused"
            var target = existing[path] ?? DeveloperTargetResult(
                id: path,
                title: rule.title,
                subtitle: "",
                path: path,
                iconName: "calendar.badge.clock",
                assessment: SafetyAdvisor.assess(path: path),
                exists: FileManager.default.fileExists(atPath: path),
                diskSize: autoCleanFolderSizes[rule.id] ?? 0,
                itemCount: 0,
                isScanning: false
            )
            target = DeveloperTargetResult(
                id: target.id,
                title: rule.title,
                subtitle: "\(shortPath) · \(state)",
                path: target.path,
                iconName: target.iconName,
                assessment: target.assessment,
                exists: target.exists,
                diskSize: target.diskSize,
                itemCount: target.itemCount,
                isScanning: target.isScanning,
                scheduleRuleID: rule.id
            )
            scheduled.append(target)
        }

        developerTargets = builtIn + scheduled
        let validIDs = Set(developerTargets.map(\.id))
        selectedDeveloperTargetIDs = selectedDeveloperTargetIDs.intersection(validIDs)
    }

    /// Ticked by default after a scan: safe built-in caches, and every folder you scheduled
    /// (you already chose to empty those automatically).
    private func isSelectedByDefault(_ target: DeveloperTargetResult) -> Bool {
        guard target.exists, target.diskSize > 0, !target.isCommandOnly else { return false }
        if target.isScheduledFolder { return SafetyAdvisor.canSchedule(path: target.path) }
        return target.assessment.level == .safe
    }

    func refreshDeveloperTargets() async {
        guard !isScanningDeveloperTargets else { return }
        isScanningDeveloperTargets = true
        refreshVolumeStatus()
        syncScheduledDeveloperTargets()

        for index in developerTargets.indices {
            let path = developerTargets[index].path
            let exists = FileManager.default.fileExists(atPath: path)
            developerTargets[index].exists = exists
            developerTargets[index].isScanning = exists
            if !exists {
                developerTargets[index].diskSize = 0
                developerTargets[index].itemCount = 0
            }
        }

        let targetsSnapshot = developerTargets
        await withTaskGroup(of: (String, DiskNode?).self) { group in
            for target in targetsSnapshot where target.exists {
                group.addTask {
                    let scanner = NcduScanner()
                    let node = try? await scanner.scanDirectory(at: target.path)
                    return (target.id, node)
                }
            }

            for await (targetID, node) in group {
                if let idx = developerTargets.firstIndex(where: { $0.id == targetID }) {
                    developerTargets[idx].isScanning = false
                    if let node {
                        developerTargets[idx].diskSize = node.effectiveSize
                        developerTargets[idx].itemCount = node.itemCount
                        developerTargets[idx].exists = node.effectiveSize > 0
                    } else {
                        developerTargets[idx].diskSize = 0
                    }
                }
            }
        }

        developerTargets.sort { lhs, rhs in
            if lhs.exists != rhs.exists { return lhs.exists }
            return lhs.diskSize > rhs.diskSize
        }

        selectedDeveloperTargetIDs = Set(
            developerTargets
                .filter(isSelectedByDefault)
                .map(\.id)
        )

        isScanningDeveloperTargets = false
        refreshVolumeStatus()
    }

    func selectAllSafeDeveloperTargets() {
        selectedDeveloperTargetIDs = Set(
            developerTargets
                .filter(isSelectedByDefault)
                .map(\.id)
        )
    }

    func toggleDeveloperTargetSelection(_ target: DeveloperTargetResult) {
        guard target.exists, target.assessment.level != .protected, !target.isCommandOnly else { return }
        if selectedDeveloperTargetIDs.contains(target.id) {
            selectedDeveloperTargetIDs.remove(target.id)
        } else {
            selectedDeveloperTargetIDs.insert(target.id)
        }
    }

    func cleanSelectedDeveloperTargets(mode: DeletionMode) async {
        let targetsToClean = developerTargets.filter {
            selectedDeveloperTargetIDs.contains($0.id) && $0.exists && $0.assessment.level != .protected && !$0.isCommandOnly
        }
        guard !targetsToClean.isEmpty else { return }

        var errors: [String] = []
        var touchedRules = false
        for target in targetsToClean {
            do {
                if let ruleID = target.scheduleRuleID {
                    // Scheduled folders are emptied, not removed, just like the scheduled cleanup.
                    _ = try DiskCleanupService.cleanWatchedTarget(at: target.path, mode: mode)
                    if let idx = autoCleanRules.firstIndex(where: { $0.id == ruleID }) {
                        autoCleanRules[idx].lastCleanedAt = Date()
                        autoCleanRules[idx].lastStatusNote = "+\(ByteFormatting.string(target.diskSize)) cleaned by hand"
                        autoCleanRules[idx].totalFreedBytes += target.diskSize
                        touchedRules = true
                    }
                } else {
                    try DiskCleanupService.deleteItem(at: target.path, mode: mode)
                }
                let record = CleanupRecord(
                    timestamp: Date(),
                    name: target.title,
                    originalPath: target.path,
                    freedBytes: target.diskSize,
                    mode: mode
                )
                cleanupHistory.insert(record, at: 0)
                totalSessionFreedBytes += target.diskSize
                selectedDeveloperTargetIDs.remove(target.id)
            } catch {
                errors.append("\(target.title): \(error.localizedDescription)")
            }
        }

        if touchedRules {
            saveAutoCleanRules()
            Task { await refreshAutoCleanFolderSizes() }
        }

        await refreshDeveloperTargets()

        if !errors.isEmpty {
            showAlert(title: "Some Folders Could Not Be Cleaned", message: errors.joined(separator: "\n"))
        }
    }

    // MARK: - Build artifact scanning (Build Cleaner section)

    var selectedBuildArtifactBytes: Int64 {
        buildArtifacts
            .filter { selectedBuildArtifactIDs.contains($0.id) }
            .reduce(0) { $0 + $1.diskSize }
    }

    var totalFoundBuildArtifactBytes: Int64 {
        buildArtifacts.reduce(0) { $0 + $1.diskSize }
    }

    /// Bytes of the artifacts whose sizes are already known during a scan.
    var buildScanMeasuredBytes: Int64 {
        buildArtifacts.filter { !$0.isScanning }.reduce(0) { $0 + $1.diskSize }
    }

    var verifiedBuildArtifactCount: Int {
        buildArtifacts.filter { $0.verification == .verified }.count
    }

    var likelyBuildArtifactCount: Int {
        buildArtifacts.filter { $0.verification == .likely }.count
    }

    /// The artifacts matching both active filters — everything the list currently shows.
    var filteredBuildArtifacts: [BuildArtifact] {
        buildArtifacts.filter { artifact in
            let matchesVerification: Bool
            switch buildArtifactFilter {
            case .all: matchesVerification = true
            case .verified: matchesVerification = artifact.verification == .verified
            case .likely: matchesVerification = artifact.verification == .likely
            }
            let matchesEcosystem = buildEcosystemFilter == nil || artifact.ecosystem == buildEcosystemFilter
            return matchesVerification && matchesEcosystem
        }
    }

    /// Ecosystems present in the results with their counts, biggest group first —
    /// feeds the Language filter menu.
    var buildEcosystemCounts: [(BuildEcosystem, Int)] {
        Dictionary(grouping: buildArtifacts, by: \.ecosystem)
            .map { ($0.key, $0.value.count) }
            .sorted { lhs, rhs in
                lhs.1 != rhs.1 ? lhs.1 > rhs.1 : lhs.0.displayName < rhs.0.displayName
            }
    }

    var filteredVerifiedCount: Int {
        filteredBuildArtifacts.filter { $0.verification == .verified }.count
    }

    var filteredLikelyCount: Int {
        filteredBuildArtifacts.filter { $0.verification == .likely }.count
    }

    var filteredSelectedCount: Int {
        filteredBuildArtifacts.filter { selectedBuildArtifactIDs.contains($0.id) }.count
    }

    func chooseAndScanBuildArtifacts() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = "Choose a Projects Folder"
        panel.message = "Build output folders (target, build, bin, dist…) are searched inside this folder."
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = false
        panel.prompt = "Scan"
        if panel.runModal() == .OK, let url = panel.url {
            selectedSection = .buildArtifacts
            startBuildArtifactScan(path: url.path)
        }
    }

    func startBuildArtifactScan(path: String) {
        let expanded = (path as NSString).expandingTildeInPath
        buildScanTask?.cancel()
        buildArtifactScanner.cancelActiveScan()

        buildScanRootPath = expanded
        buildArtifacts = []
        selectedBuildArtifactIDs = []
        buildScanMeasuredCount = 0
        // Results change, so an ecosystem picked for the previous scan may no longer exist.
        buildEcosystemFilter = nil
        isScanningBuildArtifacts = true
        buildScanProgressText = "Starting…"

        buildScanTask = Task { [weak self] in
            guard let self else { return }
            do {
                let discovered = try await buildArtifactScanner.scanForBuildArtifacts(at: expanded) { [weak self] latestFolder in
                    Task { @MainActor [weak self] in
                        self?.buildScanProgressText = "Scanning \(latestFolder)…"
                    }
                }
                guard !Task.isCancelled else { return }

                buildArtifacts = discovered
                    .map { found in
                        BuildArtifact(
                            id: found.path,
                            projectName: found.projectName,
                            projectPath: found.projectPath,
                            ecosystem: found.ecosystem,
                            folderName: found.folderName,
                            path: found.path,
                            verification: found.verification,
                            matchedSignals: found.matchedSignals,
                            diskSize: 0,
                            itemCount: 0,
                            isScanning: true
                        )
                    }
                    .sorted {
                        $0.projectPath == $1.projectPath
                            ? $0.folderName.localizedCaseInsensitiveCompare($1.folderName) == .orderedAscending
                            : $0.projectPath.localizedCaseInsensitiveCompare($1.projectPath) == .orderedAscending
                    }
                buildScanProgressText = ""

                await measureBuildArtifactSizes()
                guard !Task.isCancelled else { return }
                finishBuildArtifactScan()
            } catch is CancellationError {
                resetBuildArtifactScanState()
            } catch BuildArtifactScannerError.cancelled {
                resetBuildArtifactScanState()
            } catch {
                resetBuildArtifactScanState()
                showAlert(title: "Scan Error", message: error.localizedDescription)
            }
        }
    }

    func cancelBuildArtifactScan() {
        buildScanTask?.cancel()
        buildArtifactScanner.cancelActiveScan()
        resetBuildArtifactScanState()
    }

    private func resetBuildArtifactScanState() {
        isScanningBuildArtifacts = false
        buildScanProgressText = ""
        buildScanMeasuredCount = 0
        for index in buildArtifacts.indices where buildArtifacts[index].isScanning {
            buildArtifacts[index].isScanning = false
        }
    }

    /// Measures every found folder with ncdu, a few at a time, so the list shows
    /// real sizes instead of estimates.
    private func measureBuildArtifactSizes() async {
        let ids = buildArtifacts.map(\.id)
        let chunkSize = 6
        for chunkStart in stride(from: 0, to: ids.count, by: chunkSize) {
            if Task.isCancelled { return }
            let chunk = Array(ids[chunkStart..<min(chunkStart + chunkSize, ids.count)])
            let chunkResults: [(String, DiskNode?)] = await withTaskGroup(of: (String, DiskNode?).self) { group in
                for id in chunk {
                    group.addTask {
                        let scanner = NcduScanner()
                        let node = try? await scanner.scanDirectory(at: id)
                        return (id, node)
                    }
                }
                var results: [(String, DiskNode?)] = []
                results.reserveCapacity(chunk.count)
                for await result in group {
                    results.append(result)
                }
                return results
            }

            // Apply the whole chunk in one assignment, so SwiftUI repaints once per
            // chunk instead of once per folder — with hundreds of rows, per-item
            // publishes make the whole list stutter.
            var updated = buildArtifacts
            for (id, node) in chunkResults {
                guard let index = updated.firstIndex(where: { $0.id == id }) else { continue }
                updated[index].isScanning = false
                updated[index].diskSize = node?.effectiveSize ?? 0
                updated[index].itemCount = node?.itemCount ?? 0
            }
            buildArtifacts = updated
            buildScanMeasuredCount += chunkResults.count
        }
    }

    private func finishBuildArtifactScan() {
        // Empty folders stay listed: they are verified build folders that happen to be
        // already clean, and removing them is harmless. Only folders that vanished
        // between discovery and measuring are dropped.
        buildArtifacts.removeAll { !$0.isScanning && !FileManager.default.fileExists(atPath: $0.path) }
        buildArtifacts.sort { $0.diskSize > $1.diskSize }
        selectedBuildArtifactIDs = Set(
            buildArtifacts
                .filter { $0.verification == .verified }
                .map(\.id)
        )
        isScanningBuildArtifacts = false
        buildScanProgressText = ""
        buildScanMeasuredCount = 0
    }

    func toggleBuildArtifactSelection(_ artifact: BuildArtifact) {
        if selectedBuildArtifactIDs.contains(artifact.id) {
            selectedBuildArtifactIDs.remove(artifact.id)
        } else {
            selectedBuildArtifactIDs.insert(artifact.id)
        }
    }

    /// The Select menu always works on the currently shown (filtered) rows only,
    /// so selections made in other filter scopes are never touched.
    func selectAllShownBuildArtifacts() {
        selectedBuildArtifactIDs.formUnion(filteredBuildArtifacts.map(\.id))
    }

    func selectVerifiedShownBuildArtifacts() {
        selectedBuildArtifactIDs.formUnion(filteredBuildArtifacts.filter { $0.verification == .verified }.map(\.id))
    }

    func selectLikelyShownBuildArtifacts() {
        selectedBuildArtifactIDs.formUnion(filteredBuildArtifacts.filter { $0.verification == .likely }.map(\.id))
    }

    func deselectShownBuildArtifacts() {
        selectedBuildArtifactIDs.subtract(filteredBuildArtifacts.map(\.id))
    }

    func cleanSelectedBuildArtifacts(mode: DeletionMode) async {
        let targets = buildArtifacts.filter { selectedBuildArtifactIDs.contains($0.id) }
        guard !targets.isEmpty else { return }

        var errors: [String] = []
        for artifact in targets {
            do {
                try DiskCleanupService.deleteItem(at: artifact.path, mode: mode)
                let record = CleanupRecord(
                    timestamp: Date(),
                    name: "\(artifact.folderName) — \(artifact.projectName)",
                    originalPath: artifact.path,
                    freedBytes: artifact.diskSize,
                    mode: mode
                )
                cleanupHistory.insert(record, at: 0)
                totalSessionFreedBytes += artifact.diskSize
                selectedBuildArtifactIDs.remove(artifact.id)
                buildArtifacts.removeAll { $0.id == artifact.id }
            } catch {
                errors.append("\(artifact.path): \(error.localizedDescription)")
            }
        }

        refreshVolumeStatus()
        Task {
            await refreshDeveloperTargets()
        }

        if !errors.isEmpty {
            showAlert(title: "Some Folders Could Not Be Cleaned", message: errors.joined(separator: "\n"))
        }
    }

    func startExplorerScan(path: String) {
        let expanded = (path as NSString).expandingTildeInPath
        selectedSection = .explorer
        explorerScanTask?.cancel()
        explorerScanner.cancelActiveScan()

        isScanningExplorer = true
        explorerProgressText = "Starting…"

        explorerScanTask = Task { [weak self] in
            guard let strongSelf = self else { return }
            do {
                let root = try await strongSelf.explorerScanner.scanDirectory(at: expanded) { [weak self] progress in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        let streamSize = ByteFormatting.string(progress.bytesRead)
                        self.explorerProgressText = "\(streamSize) read · \(progress.latestItemName)"
                    }
                }
                guard !Task.isCancelled else { return }
                strongSelf.scannedRootNode = root
                strongSelf.currentDirectoryPath = root.path
                strongSelf.focusedNode = root.children.first ?? root
                strongSelf.basketItems = strongSelf.basketItems.filter { FileManager.default.fileExists(atPath: $0.key) }
                strongSelf.isScanningExplorer = false
                strongSelf.explorerProgressText = ""
                strongSelf.refreshVolumeStatus()
            } catch is CancellationError {
                strongSelf.isScanningExplorer = false
                strongSelf.explorerProgressText = ""
            } catch NcduScannerError.cancelled {
                strongSelf.isScanningExplorer = false
                strongSelf.explorerProgressText = ""
            } catch {
                strongSelf.isScanningExplorer = false
                strongSelf.explorerProgressText = ""
                strongSelf.showAlert(title: "Scan Error", message: error.localizedDescription)
            }
        }
    }

    func cancelExplorerScan() {
        explorerScanTask?.cancel()
        explorerScanner.cancelActiveScan()
        isScanningExplorer = false
        explorerProgressText = ""
    }

    func chooseAndScanDirectory() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = "Choose a Folder to Scan"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        if panel.runModal() == .OK, let url = panel.url {
            startExplorerScan(path: url.path)
        }
    }

    func drillInto(_ node: DiskNode) {
        focusedNode = node
        if node.isDirectory {
            currentDirectoryPath = node.path
        }
    }

    func navigateUp() {
        let crumbs = breadcrumbNodes
        guard crumbs.count >= 2 else { return }
        let parent = crumbs[crumbs.count - 2]
        currentDirectoryPath = parent.path
        focusedNode = parent
    }

    func isInBasket(_ node: DiskNode) -> Bool {
        basketItems[node.path] != nil
    }

    func toggleBasket(for node: DiskNode) {
        let assessment = SafetyAdvisor.assess(path: node.path)
        if assessment.isLockedByDefault {
            showAlert(
                title: "This Folder Is Locked",
                message: "The folder '\(node.name)' (\(assessment.category)) is locked to protect your data.\n\n\(assessment.explanation)"
            )
            return
        }

        if basketItems[node.path] != nil {
            basketItems.removeValue(forKey: node.path)
        } else {
            basketItems = basketItems.filter { existingPath, _ in
                !existingPath.hasPrefix(node.path + "/") && !node.path.hasPrefix(existingPath + "/")
            }
            basketItems[node.path] = node
        }
    }

    func clearBasket() {
        basketItems.removeAll()
    }

    func deleteSingleNode(_ node: DiskNode, mode: DeletionMode) {
        let assessment = SafetyAdvisor.assess(path: node.path)
        guard !assessment.isLockedByDefault else {
            showAlert(title: "Protected Folder", message: assessment.explanation)
            return
        }

        do {
            try DiskCleanupService.deleteItem(at: node.path, mode: mode)
            recordDeletionAndPruneTree(nodes: [node], mode: mode)
        } catch {
            showAlert(title: "Delete Error", message: error.localizedDescription)
        }
    }

    func cleanBasket(mode: DeletionMode) {
        let items = Array(basketItems.values)
        guard !items.isEmpty else { return }

        var deleted: [DiskNode] = []
        var errors: [String] = []

        for item in items {
            do {
                try DiskCleanupService.deleteItem(at: item.path, mode: mode)
                deleted.append(item)
                basketItems.removeValue(forKey: item.path)
            } catch {
                errors.append("\(item.name): \(error.localizedDescription)")
            }
        }

        if !deleted.isEmpty {
            recordDeletionAndPruneTree(nodes: deleted, mode: mode)
        }
        if !errors.isEmpty {
            showAlert(title: "Some Items Could Not Be Deleted", message: errors.joined(separator: "\n"))
        }
    }

    private func recordDeletionAndPruneTree(nodes: [DiskNode], mode: DeletionMode) {
        let deletedPaths = Set(nodes.map(\.path))
        for node in nodes {
            let record = CleanupRecord(
                timestamp: Date(),
                name: node.name,
                originalPath: node.path,
                freedBytes: node.effectiveSize,
                mode: mode
            )
            cleanupHistory.insert(record, at: 0)
            totalSessionFreedBytes += node.effectiveSize
            basketItems.removeValue(forKey: node.path)
        }

        if let root = scannedRootNode {
            scannedRootNode = pruneNode(root, removingPaths: deletedPaths)
            if let newRoot = scannedRootNode,
               findNode(in: newRoot, matchingPath: currentDirectoryPath) == nil {
                currentDirectoryPath = newRoot.path
            }
            focusedNode = currentNode?.children.first
        }

        refreshVolumeStatus()
        Task {
            await refreshDeveloperTargets()
        }
    }

    private func findNode(in node: DiskNode, matchingPath path: String) -> DiskNode? {
        if node.path == path { return node }
        guard path.hasPrefix(node.path == "/" ? "/" : node.path + "/") else { return nil }
        for child in node.children {
            if let found = findNode(in: child, matchingPath: path) {
                return found
            }
        }
        return nil
    }

    private func pruneNode(_ node: DiskNode, removingPaths: Set<String>) -> DiskNode? {
        if removingPaths.contains(node.path) {
            return nil
        }
        guard node.isDirectory else { return node }

        var updatedChildren: [DiskNode] = []
        var removedDiskBytes: Int64 = 0
        var removedApparentBytes: Int64 = 0
        var removedCount = 0

        for child in node.children {
            if removingPaths.contains(child.path) {
                removedDiskBytes += child.diskSize
                removedApparentBytes += child.apparentSize
                removedCount += child.itemCount
            } else if let kept = pruneNode(child, removingPaths: removingPaths) {
                removedDiskBytes += (child.diskSize - kept.diskSize)
                removedApparentBytes += (child.apparentSize - kept.apparentSize)
                removedCount += (child.itemCount - kept.itemCount)
                updatedChildren.append(kept)
            }
        }

        updatedChildren.sort { $0.effectiveSize > $1.effectiveSize }

        return DiskNode(
            id: node.id,
            name: node.name,
            path: node.path,
            isDirectory: true,
            diskSize: max(0, node.diskSize - removedDiskBytes),
            apparentSize: max(0, node.apparentSize - removedApparentBytes),
            itemCount: max(1, node.itemCount - removedCount),
            hasReadError: node.hasReadError,
            children: updatedChildren
        )
    }

    private func showAlert(title: String, message: String) {
        alertTitle = title
        alertMessage = message
        isShowingAlert = true
    }

    var activeAutoCleanRuleCount: Int {
        autoCleanRules.filter(\.isEnabled).count
    }

    func hasAutoCleanRule(for path: String) -> Bool {
        autoCleanRule(for: path) != nil
    }

    func autoCleanRule(for path: String) -> AutoCleanRule? {
        let canonical = SafetyAdvisor.canonicalPath(path)
        return autoCleanRules.first { SafetyAdvisor.canonicalPath($0.path) == canonical }
    }

    /// Adds a folder to Schedules, or changes the interval if it is already there.
    /// - Parameter openSchedules: when true, an existing rule opens the Schedules page.
    /// - Returns: false if the folder cannot be scheduled.
    @discardableResult
    func addAutoCleanRule(
        title: String? = nil,
        path: String,
        interval: AutoCleanInterval = .weekly,
        minSizeBytes: Int64 = AutoCleanMinSizeOption.gb1.rawValue,
        mode: DeletionMode = .trash,
        openSchedules: Bool = true,
        showsAlert: Bool = true
    ) -> Bool {
        let expanded = SafetyAdvisor.canonicalPath(path)
        let assessment = SafetyAdvisor.assess(path: expanded)
        if !SafetyAdvisor.canSchedule(path: expanded) {
            if showsAlert {
                showAlert(
                    title: "This Folder Cannot Be Scheduled",
                    message: "The folder '\((expanded as NSString).lastPathComponent)' (\(assessment.category)) cannot be cleaned on a schedule. Locked items and your personal folders (Documents, Desktop, Pictures, Music, Movies) are never cleaned automatically."
                )
            }
            return false
        }

        if let existingIndex = autoCleanRules.firstIndex(where: { SafetyAdvisor.canonicalPath($0.path) == expanded }) {
            autoCleanRules[existingIndex].isEnabled = true
            autoCleanRules[existingIndex].interval = interval
            saveAutoCleanRules()
            if openSchedules {
                selectedSection = .autoClean
            }
            return true
        }

        let resolvedTitle = title ?? (expanded as NSString).lastPathComponent
        let newRule = AutoCleanRule(
            id: UUID(),
            title: resolvedTitle,
            path: expanded,
            interval: interval,
            minSizeBytes: minSizeBytes,
            deletionModeRaw: mode.rawValue,
            isEnabled: true,
            deferIfAppRunning: true,
            createdAt: Date(),
            lastCleanedAt: nil,
            lastStatusNote: "Just added",
            totalFreedBytes: 0
        )

        autoCleanRules.append(newRule)
        saveAutoCleanRules()
        Task {
            await refreshAutoCleanFolderSizes()
        }
        return true
    }

    /// Adds every selected folder to Schedules with the same interval.
    /// Files and folders that cannot be scheduled are skipped and listed in one alert.
    func scheduleBasketFolders(interval: AutoCleanInterval) {
        let nodes = basketItems.values.sorted { $0.path < $1.path }
        var added = 0
        var skipped: [String] = []
        for node in nodes {
            guard node.isDirectory else {
                skipped.append(node.name)
                continue
            }
            let ok = addAutoCleanRule(
                title: node.name,
                path: node.path,
                interval: interval,
                minSizeBytes: AutoCleanMinSizeOption.anySize.rawValue,
                openSchedules: false,
                showsAlert: false
            )
            if ok { added += 1 } else { skipped.append(node.name) }
        }

        if skipped.isEmpty {
            clearBasket()
            selectedSection = .autoClean
        } else {
            let list = skipped.prefix(8).joined(separator: "\n")
            let more = skipped.count > 8 ? "\n…and \(skipped.count - 8) more" : ""
            showAlert(
                title: added > 0 ? "\(added) Folders Scheduled" : "Nothing Was Scheduled",
                message: "These items were skipped. Only folders can be scheduled, and locked or personal folders are never cleaned automatically:\n\n\(list)\(more)"
            )
        }
    }

    func chooseFolderForAutoClean() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = "Choose a Folder to Clean on a Schedule"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        if panel.runModal() == .OK, let url = panel.url {
            addAutoCleanRule(path: url.path, interval: .weekly, minSizeBytes: AutoCleanMinSizeOption.anySize.rawValue)
        }
    }

    func updateAutoCleanRule(_ updated: AutoCleanRule) {
        guard let idx = autoCleanRules.firstIndex(where: { $0.id == updated.id }) else { return }
        autoCleanRules[idx] = updated
        saveAutoCleanRules()
    }

    func removeAutoCleanRule(id: UUID) {
        autoCleanRules.removeAll { $0.id == id }
        autoCleanFolderSizes.removeValue(forKey: id)
        saveAutoCleanRules()
    }

    func refreshAutoCleanFolderSizes() async {
        guard !autoCleanRules.isEmpty, !isRefreshingAutoCleanSizes else { return }
        isRefreshingAutoCleanSizes = true
        let snapshot = autoCleanRules

        await withTaskGroup(of: (UUID, Int64).self) { group in
            for rule in snapshot {
                group.addTask {
                    guard FileManager.default.fileExists(atPath: rule.path) else {
                        return (rule.id, 0)
                    }
                    let scanner = NcduScanner()
                    let node = try? await scanner.scanDirectory(at: rule.path)
                    return (rule.id, node?.effectiveSize ?? 0)
                }
            }

            for await (id, bytes) in group {
                autoCleanFolderSizes[id] = bytes
            }
        }

        isRefreshingAutoCleanSizes = false
    }

    func runAutoCleanRuleNow(id: UUID) async {
        guard let idx = autoCleanRules.firstIndex(where: { $0.id == id }) else { return }
        let rule = autoCleanRules[idx]
        let result = await executeRule(rule, ignoreMinSize: true)
        autoCleanRules[idx] = result.updatedRule
        saveAutoCleanRules()
        await refreshAutoCleanFolderSizes()
        await refreshDeveloperTargets()
    }

    func evaluateDueAutoCleanRules() async {
        guard !autoCleanRules.isEmpty else { return }
        var cleanedTitles: [String] = []
        var totalFreed: Int64 = 0
        var didMutate = false

        for idx in autoCleanRules.indices {
            let rule = autoCleanRules[idx]
            guard rule.isDueNow else { continue }
            let outcome = await executeRule(rule, ignoreMinSize: false)
            autoCleanRules[idx] = outcome.updatedRule
            didMutate = true
            if outcome.freedBytes > 0 {
                cleanedTitles.append(rule.title)
                totalFreed += outcome.freedBytes
            }
        }

        if didMutate {
            saveAutoCleanRules()
            await refreshAutoCleanFolderSizes()
            if totalFreed > 0 {
                await refreshDeveloperTargets()
                DiskNotificationService.shared.deliverAutoCleanSummaryNotification(
                    cleanedTitles: cleanedTitles,
                    totalFreedBytes: totalFreed
                )
            }
        }
    }

    private func executeRule(_ rule: AutoCleanRule, ignoreMinSize: Bool) async -> (updatedRule: AutoCleanRule, freedBytes: Int64) {
        var mutable = rule
        let assessment = SafetyAdvisor.assess(path: rule.path)

        if mutable.deferIfAppRunning {
            let running = SafetyAdvisor.runningRelatedApps(for: assessment)
            if !running.isEmpty {
                mutable.lastStatusNote = "\(running.joined(separator: ", ")) is open, cleanup postponed"
                return (mutable, 0)
            }
        }

        guard FileManager.default.fileExists(atPath: rule.path) else {
            mutable.lastCleanedAt = Date()
            mutable.lastStatusNote = "folder not found"
            return (mutable, 0)
        }

        let scanner = NcduScanner()
        let currentSize = (try? await scanner.scanDirectory(at: rule.path))?.effectiveSize ?? 0

        if !ignoreMinSize && rule.minSizeBytes > 0 && currentSize < rule.minSizeBytes {
            mutable.lastCleanedAt = Date()
            mutable.lastStatusNote = "skipped, only \(ByteFormatting.string(currentSize))"
            return (mutable, 0)
        }

        guard currentSize > 0 else {
            mutable.lastCleanedAt = Date()
            mutable.lastStatusNote = "already empty"
            return (mutable, 0)
        }

        do {
            let count = try DiskCleanupService.cleanWatchedTarget(at: rule.path, mode: .trash)
            mutable.lastCleanedAt = Date()
            if count > 0 {
                mutable.totalFreedBytes += currentSize
                mutable.lastStatusNote = "+\(ByteFormatting.string(currentSize)) cleaned"
                let record = CleanupRecord(
                    timestamp: Date(),
                    name: "\(rule.title) (Auto)",
                    originalPath: rule.path,
                    freedBytes: currentSize,
                    mode: .trash
                )
                cleanupHistory.insert(record, at: 0)
                totalSessionFreedBytes += currentSize
                refreshVolumeStatus()
                return (mutable, currentSize)
            } else {
                mutable.lastStatusNote = "nothing to clean"
                return (mutable, 0)
            }
        } catch {
            mutable.lastStatusNote = "Error: \(error.localizedDescription)"
            return (mutable, 0)
        }
    }

    private func startAutoCleanScheduler() {
        autoCleanSchedulerTimer?.invalidate()
        autoCleanSchedulerTimer = Timer.scheduledTimer(withTimeInterval: 900, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.evaluateDueAutoCleanRules()
            }
        }
    }

    private func saveAutoCleanRules() {
        AutoCleanStore.saveRules(autoCleanRules)
        syncScheduledDeveloperTargets()
    }
}

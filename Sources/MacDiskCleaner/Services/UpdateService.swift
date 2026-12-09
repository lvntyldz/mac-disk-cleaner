import AppKit
import Foundation

/// Keeps the app up to date from GitHub Releases.
///
/// How it works:
/// 1. Every few hours it asks GitHub for the latest release.
/// 2. If that release is newer, it downloads the zip and unpacks it next to the app.
/// 3. It checks the new app: same bundle id, newer version, valid code signature.
/// 4. It swaps the new app in when the app is idle in the menu bar (and restarts),
///    or when the app quits. The user can also restart from the menu bar panel.
@MainActor
final class UpdateService: ObservableObject {
    static let shared = UpdateService()

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case downloading(String)
        case readyToInstall(String)
        /// A new version exists, but this copy cannot replace itself (see `cannotUpdateReason`).
        case availableToDownload(String)
        case failed(String)
    }

    @Published private(set) var state: State = .idle

    private let repository = "lvntyldz/mac-disk-cleaner"
    private let checkInterval: TimeInterval = 6 * 60 * 60
    private var timer: Timer?
    private var isBusy: () -> Bool = { false }
    private var preparedApp: URL?
    private var stagingDirectory: URL?

    private init() {}

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    private var installedAppURL: URL { Bundle.main.bundleURL }

    static let repositoryPage = URL(string: "https://github.com/lvntyldz/mac-disk-cleaner")!
    static let releasesPage = URL(string: "https://github.com/lvntyldz/mac-disk-cleaner/releases/latest")!

    /// Why this copy cannot update itself, in words for the user. nil when it can.
    var cannotUpdateReason: String? {
        let path = installedAppURL.path
        if path.contains("/AppTranslocation/") {
            return "macOS runs this copy from a temporary place. Move the app to your Applications folder with Finder, then open it again."
        }
        if installedAppURL.pathExtension != "app" { return "Updates work only in the installed app." }
        if !canUpdateItself { return "The app cannot write to its folder. Move it to your Applications folder." }
        return nil
    }

    /// Only an installed .app that we can write to updates itself (not `swift run`).
    var canUpdateItself: Bool {
        let appURL = installedAppURL
        return appURL.pathExtension == "app"
            && Bundle.main.bundleIdentifier != nil
            && FileManager.default.isWritableFile(atPath: appURL.deletingLastPathComponent().path)
            && FileManager.default.isWritableFile(atPath: appURL.path)
    }

    func start(isBusy: @escaping () -> Bool) {
        guard installedAppURL.pathExtension == "app", timer == nil else { return }
        self.isBusy = isBusy
        Task { await checkForUpdates() }
        timer = Timer.scheduledTimer(withTimeInterval: checkInterval, repeats: true) { _ in
            Task { @MainActor in await UpdateService.shared.checkForUpdates() }
        }
    }

    // MARK: - Check and download

    func checkForUpdates() async {
        switch state {
        case .checking, .downloading: return
        case .readyToInstall:
            installIfIdle()
            return
        default: break
        }
        state = .checking
        do {
            guard let release = try await fetchLatestRelease(),
                  Self.isVersion(release.version, newerThan: currentVersion) else {
                state = .upToDate
                return
            }
            guard canUpdateItself else {
                state = .availableToDownload(release.version)
                return
            }
            state = .downloading(release.version)
            let app = try await downloadAndPrepare(release)
            preparedApp = app
            state = .readyToInstall(release.version)
            installIfIdle()
        } catch {
            cleanUpStaging()
            state = .failed(error.localizedDescription)
        }
    }

    private struct Release {
        let version: String
        let zipURL: URL
    }

    private func fetchLatestRelease() async throws -> Release? {
        guard let url = URL(string: "https://api.github.com/repos/\(repository)/releases/latest") else { return nil }
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("MacDiskCleaner-Updater", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 30

        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String,
              let assets = json["assets"] as? [[String: Any]] else { return nil }

        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        let zip = assets.first { ($0["name"] as? String) == "MacDiskCleaner-\(version).zip" }
        guard let link = zip?["browser_download_url"] as? String,
              let zipURL = URL(string: link),
              zipURL.scheme == "https",
              zipURL.host == "github.com" else { return nil }
        return Release(version: version, zipURL: zipURL)
    }

    private func downloadAndPrepare(_ release: Release) async throws -> URL {
        let fm = FileManager.default
        // A folder on the same disk as the app, so the final swap is a quick rename.
        let staging = try fm.url(
            for: .itemReplacementDirectory,
            in: .userDomainMask,
            appropriateFor: installedAppURL,
            create: true
        )
        stagingDirectory = staging

        var request = URLRequest(url: release.zipURL)
        request.setValue("MacDiskCleaner-Updater", forHTTPHeaderField: "User-Agent")
        let (downloaded, response) = try await URLSession.shared.download(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw UpdateError.downloadFailed
        }
        let zipFile = staging.appendingPathComponent("update.zip")
        try fm.moveItem(at: downloaded, to: zipFile)

        let unpacked = staging.appendingPathComponent("unpacked")
        let newApp = unpacked.appendingPathComponent(installedAppURL.lastPathComponent)
        let bundleID = Bundle.main.bundleIdentifier
        // Unpacking and checking the signature run off the main thread.
        try await Task.detached {
            try Self.run("/usr/bin/ditto", ["-x", "-k", zipFile.path, unpacked.path])
            try Self.verify(newApp, expectedVersion: release.version, bundleID: bundleID)
        }.value
        return newApp
    }

    nonisolated private static func verify(_ app: URL, expectedVersion: String, bundleID: String?) throws {
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleIdentifier"] as? String == bundleID,
              info["CFBundleShortVersionString"] as? String == expectedVersion else {
            throw UpdateError.invalidApp
        }
        do {
            try Self.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
        } catch {
            throw UpdateError.invalidApp
        }
    }

    /// Used by the app menu: checks now and always tells the user the result.
    func checkForUpdatesAndReport() async {
        await checkForUpdates()
        let alert = NSAlert()
        switch state {
        case .upToDate, .idle:
            alert.messageText = "You Have the Latest Version"
            alert.informativeText = "Mac Disk Cleaner \(currentVersion) is the newest version."
        case .readyToInstall(let version):
            alert.messageText = "Version \(version) Is Ready"
            alert.informativeText = "Restart the app now to finish the update."
            alert.addButton(withTitle: "Restart Now")
            alert.addButton(withTitle: "Later")
            if alert.runModal() == .alertFirstButtonReturn { installAndRestart() }
            return
        case .availableToDownload(let version):
            alert.messageText = "Version \(version) Is Available"
            alert.informativeText = (cannotUpdateReason ?? "") + "\n\nYou can also download it from GitHub."
            alert.addButton(withTitle: "Open Download Page")
            alert.addButton(withTitle: "Later")
            if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(Self.releasesPage) }
            return
        case .failed(let message):
            alert.messageText = "Could Not Check for Updates"
            alert.informativeText = message
        case .checking, .downloading:
            alert.messageText = "An Update Is Downloading"
            alert.informativeText = "You will see a Restart to Update button in the menu bar when it is ready."
        }
        alert.runModal()
    }

    // MARK: - Install

    /// Installs and restarts only when the user is not looking at the app and nothing is running.
    func installIfIdle() {
        guard preparedApp != nil, !isBusy() else { return }
        let windowOpen = NSApp.windows.contains { $0.title == "Mac Disk Cleaner" && $0.isVisible }
        guard !windowOpen else { return }
        installAndRestart()
    }

    func installAndRestart() {
        guard installPreparedApp() else { return }
        let path = installedAppURL.path
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        relaunch.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", path]
        try? relaunch.run()
        NSApp.terminate(nil)
    }

    /// Called when the app quits, so a downloaded update is never lost.
    func installOnQuit() {
        _ = installPreparedApp()
    }

    @discardableResult
    private func installPreparedApp() -> Bool {
        guard let newApp = preparedApp else { return false }
        preparedApp = nil
        do {
            _ = try FileManager.default.replaceItemAt(installedAppURL, withItemAt: newApp)
            cleanUpStaging()
            return true
        } catch {
            cleanUpStaging()
            state = .failed(error.localizedDescription)
            return false
        }
    }

    private func cleanUpStaging() {
        if let dir = stagingDirectory {
            try? FileManager.default.removeItem(at: dir)
        }
        stagingDirectory = nil
    }

    // MARK: - Helpers

    nonisolated static func isVersion(_ candidate: String, newerThan current: String) -> Bool {
        let a = candidate.split(separator: ".").map { Int($0) ?? 0 }
        let b = current.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    nonisolated private static func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw UpdateError.toolFailed(tool) }
    }

    enum UpdateError: LocalizedError {
        case downloadFailed
        case invalidApp
        case toolFailed(String)

        var errorDescription: String? {
            switch self {
            case .downloadFailed: return "The update could not be downloaded."
            case .invalidApp: return "The downloaded update did not pass the safety check."
            case .toolFailed(let tool): return "\(tool) failed while preparing the update."
            }
        }
    }
}

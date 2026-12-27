import AppKit
import Foundation

enum SafetyAdvisor {
    private static let homePath = FileManager.default.homeDirectoryForCurrentUser.path

    /// Checks a path and, if it is a symbolic link (or inside one), also the real target.
    /// The stricter result wins, so a link cannot be used to get around a lock.
    static func assess(path: String) -> SafetyAssessment {
        let normalized = normalize(path)
        let direct = assessNormalized(normalized)
        let resolved = normalize(URL(fileURLWithPath: normalized).resolvingSymlinksInPath().path)
        guard resolved != normalized else { return direct }
        let target = assessNormalized(resolved)
        return target.level.strictness > direct.level.strictness ? target : direct
    }

    /// True when a folder may be cleaned on a schedule.
    /// Locked items and anything inside your personal folders are never allowed.
    static func canSchedule(path: String) -> Bool {
        let normalized = normalize(path)
        let resolved = normalize(URL(fileURLWithPath: normalized).resolvingSymlinksInPath().path)
        if assess(path: normalized).level == .protected { return false }
        return !isInsidePersonalFolder(normalized) && !isInsidePersonalFolder(resolved)
    }

    private static func assessNormalized(_ normalized: String) -> SafetyAssessment {
        let relativeToHome = normalized.hasPrefix(homePath + "/")
            ? String(normalized.dropFirst(homePath.count + 1))
            : nil

        if isCriticalSystemRoot(normalized) {
            return SafetyAssessment(
                level: .protected,
                category: "System & Home Folder",
                explanation: "This is a macOS system folder or your home folder. Deleting it will break the system or your user account.",
                relatedAppNames: [],
                suggestedTerminalCommand: nil
            )
        }

        if let locked = lockedTreeAssessment(normalized) {
            return locked
        }

        if let rel = relativeToHome {
            if let matched = assessHomeRelativePath(rel) {
                return matched
            }
        }

        let lastComponent = (normalized as NSString).lastPathComponent
        if lastComponent == "node_modules" {
            return SafetyAssessment(
                level: .safe,
                category: "Project Dependencies",
                explanation: "This is a JavaScript/TypeScript package folder. It is safe to delete. You can install it again with npm/yarn/pnpm install.",
                relatedAppNames: [],
                suggestedTerminalCommand: nil
            )
        }

        if lastComponent == ".gradle" || lastComponent == "DerivedData" {
            return SafetyAssessment(
                level: .safe,
                category: "Build Cache",
                explanation: "These are temporary build files and cache files. They are safe to delete.",
                relatedAppNames: ["Xcode", "Android Studio"],
                suggestedTerminalCommand: nil
            )
        }

        if lastComponent == ".git" || normalized.contains("/.git/") {
            return SafetyAssessment(
                level: .protected,
                category: "Git Repository Data",
                explanation: "This holds the full version history and local commits of the project. If you delete it, you lose your git history.",
                relatedAppNames: [],
                suggestedTerminalCommand: "git gc --prune=now"
            )
        }

        if isInsidePersonalFolder(normalized) {
            return SafetyAssessment(
                level: .caution,
                category: "Your Files",
                explanation: "This is inside one of your personal folders (Documents, Desktop, Pictures, Music or Movies). Check what is inside before you delete it.",
                relatedAppNames: [],
                suggestedTerminalCommand: nil
            )
        }

        return SafetyAssessment(
            level: .neutral,
            category: "User File/Folder",
            explanation: "This is a normal folder or file. Check what is inside before you delete it.",
            relatedAppNames: [],
            suggestedTerminalCommand: nil
        )
    }

    static func runningRelatedApps(for assessment: SafetyAssessment) -> [String] {
        guard !assessment.relatedAppNames.isEmpty else { return [] }
        let runningNames = NSWorkspace.shared.runningApplications.compactMap(\.localizedName)
        return assessment.relatedAppNames.filter { target in
            runningNames.contains { running in
                running.localizedCaseInsensitiveContains(target)
            }
        }
    }

    private static func isCriticalSystemRoot(_ path: String) -> Bool {
        let protectedExactPaths: Set<String> = [
            "/",
            "/System",
            "/Applications",
            "/Library",
            "/Users",
            "/Volumes",
            "/bin",
            "/sbin",
            "/usr",
            "/private",
            homePath,
            "\(homePath)/Desktop",
            "\(homePath)/Documents",
            "\(homePath)/Pictures",
            "\(homePath)/Music",
            "\(homePath)/Movies",
            "\(homePath)/Library",
            "\(homePath)/Library/Application Support",
            "\(homePath)/Library/Keychains",
            "\(homePath)/Library/Preferences",
            "\(homePath)/.ssh",
            "\(homePath)/.gnupg"
        ]
        return protectedExactPaths.contains(path)
    }

    private static func assessHomeRelativePath(_ rel: String) -> SafetyAssessment? {
        if rel == "Library/Developer/Xcode/DerivedData" || rel.hasPrefix("Library/Developer/Xcode/DerivedData/") {
            return SafetyAssessment(
                level: .safe,
                category: "Xcode Temporary Build Data",
                explanation: "These are Xcode build files and indexes. They are safe to delete. Only the next build will take a bit longer.",
                relatedAppNames: ["Xcode"],
                suggestedTerminalCommand: nil
            )
        }

        if rel == "Library/Developer/Xcode/iOS DeviceSupport"
            || rel.hasPrefix("Library/Developer/Xcode/iOS DeviceSupport/")
            || rel == "Library/Developer/Xcode/watchOS DeviceSupport"
            || rel.hasPrefix("Library/Developer/Xcode/watchOS DeviceSupport/") {
            return SafetyAssessment(
                level: .safe,
                category: "Xcode Device Symbols",
                explanation: "These are debug symbols for real devices. They are safe to delete. Xcode downloads them again when you connect a device.",
                relatedAppNames: ["Xcode"],
                suggestedTerminalCommand: nil
            )
        }

        if rel == "Library/Developer/Xcode/Archives" || rel.hasPrefix("Library/Developer/Xcode/Archives/") {
            return SafetyAssessment(
                level: .caution,
                category: "Xcode Release Archives (.xcarchive)",
                explanation: "These are old app archives you made for the App Store or for sharing. If you do not need their symbol (dSYM) files, you can delete the old ones.",
                relatedAppNames: ["Xcode"],
                suggestedTerminalCommand: nil
            )
        }

        if rel == "Library/Developer/CoreSimulator/Caches" || rel.hasPrefix("Library/Developer/CoreSimulator/Caches/") {
            return SafetyAssessment(
                level: .safe,
                category: "iOS Simulator Cache",
                explanation: "These are temporary Simulator cache files. They are safe to clean.",
                relatedAppNames: ["Simulator", "Xcode"],
                suggestedTerminalCommand: "xcrun simctl delete unavailable"
            )
        }

        if rel == "Library/Developer/CoreSimulator/Devices" || rel.hasPrefix("Library/Developer/CoreSimulator/Devices/") {
            return SafetyAssessment(
                level: .caution,
                category: "iOS Simulator Device Data",
                explanation: "These are the virtual disks of your installed simulators. Only delete old simulators you do not use.",
                relatedAppNames: ["Simulator", "Xcode"],
                suggestedTerminalCommand: "xcrun simctl delete unavailable"
            )
        }

        if rel == "Library/Caches/JetBrains" || rel.hasPrefix("Library/Caches/JetBrains/") {
            return SafetyAssessment(
                level: .safe,
                category: "JetBrains IDE Cache",
                explanation: "This is index and Local History data for WebStorm, IntelliJ and PyCharm. Your settings and plugins are not deleted. The IDE builds the index again the next time it opens.",
                relatedAppNames: ["WebStorm", "IntelliJ", "PyCharm", "Android Studio", "GoLand", "CLion"],
                suggestedTerminalCommand: nil
            )
        }

        if rel == "Library/Logs/JetBrains" || rel.hasPrefix("Library/Logs/JetBrains/") || rel == "Library/Logs" || rel.hasPrefix("Library/Logs/") {
            return SafetyAssessment(
                level: .safe,
                category: "App Logs",
                explanation: "These are old error and activity logs. They are safe to clean.",
                relatedAppNames: [],
                suggestedTerminalCommand: nil
            )
        }

        if rel == "Library/Application Support/Claude/vm_bundles"
            || rel.hasPrefix("Library/Application Support/Claude/vm_bundles/") {
            return SafetyAssessment(
                level: .safe,
                category: "Claude Local Virtual Machine",
                explanation: "This is the Linux image (rootfs.img) for Claude Desktop Cowork/sandbox. Your normal chats are not affected. It downloads again automatically when needed.",
                relatedAppNames: ["Claude"],
                suggestedTerminalCommand: nil
            )
        }

        if rel == "Library/Containers" {
            return SafetyAssessment(
                level: .protected,
                category: "Sandboxed App Data",
                explanation: "This holds databases and logins for apps like Docker, WhatsApp, Mail, Teams and Slack. Do not delete it all at once!",
                relatedAppNames: [],
                suggestedTerminalCommand: nil
            )
        }

        if rel == "Library/Containers/com.docker.docker" || rel.hasPrefix("Library/Containers/com.docker.docker/") {
            return SafetyAssessment(
                level: .caution,
                category: "Docker Desktop Virtual Disk",
                explanation: "This holds Docker container, image and volume data (Docker.raw). Use the Docker prune command instead of deleting the folder.",
                relatedAppNames: ["Docker"],
                suggestedTerminalCommand: "docker system prune -a"
            )
        }

        if rel.hasPrefix("Library/Containers/") {
            if rel.contains("/Data/Library/Caches") {
                return SafetyAssessment(
                    level: .safe,
                    category: "App Container Cache",
                    explanation: "This is only the temporary Caches folder of a sandboxed app. You can clean it without harming your login data.",
                    relatedAppNames: [],
                    suggestedTerminalCommand: nil
                )
            }
            return SafetyAssessment(
                level: .protected,
                category: "App Local Data (Container)",
                explanation: "This holds the settings, login and database files of the app. Only delete it if you fully removed the app.",
                relatedAppNames: [],
                suggestedTerminalCommand: nil
            )
        }

        let safeCachePrefixes = [
            "Library/Caches",
            ".npm/_cacache",
            ".npm",
            ".yarn/cache",
            ".cache",
            ".gradle/caches",
            "Library/Caches/Homebrew",
            "Library/Caches/CocoaPods",
            "Library/Caches/pnpm",
            ".bun/install/cache"
        ]
        if safeCachePrefixes.contains(where: { rel == $0 || rel.hasPrefix($0 + "/") }) {
            return SafetyAssessment(
                level: .safe,
                category: "Package & App Cache",
                explanation: "This is a temporary cache of downloaded packages or apps. It is safe to clean. It is created again when needed.",
                relatedAppNames: [],
                suggestedTerminalCommand: nil
            )
        }

        if rel == "Downloads" || rel.hasPrefix("Downloads/") {
            return SafetyAssessment(
                level: .caution,
                category: "Downloads",
                explanation: "Your downloaded installers (.dmg, .zip) and documents are here. Make sure there are no important files before you clean it.",
                relatedAppNames: [],
                suggestedTerminalCommand: nil
            )
        }

        if rel.hasPrefix("Library/Application Support/") {
            return SafetyAssessment(
                level: .caution,
                category: "App Settings & Support Data",
                explanation: "App plugins, profiles and databases are kept here. Only delete folders of old apps you have removed.",
                relatedAppNames: [],
                suggestedTerminalCommand: nil
            )
        }

        return nil
    }

    /// Folders where everything inside is locked, not only the folder itself.
    private static var lockedTrees: [(path: String, category: String, explanation: String)] {
        [
            ("\(homePath)/.ssh", "SSH Keys", "Your SSH keys and settings. Deleting them can lock you out of servers and Git hosts."),
            ("\(homePath)/.gnupg", "GPG Keys", "Your GPG keys. Deleting them can make encrypted files and signed commits unusable."),
            ("\(homePath)/Library/Keychains", "Keychain", "Your saved passwords and certificates."),
            ("\(homePath)/Library/Preferences", "App Settings", "Settings for your apps and for macOS."),
            ("\(homePath)/Library/Mobile Documents", "iCloud Drive", "Files in iCloud Drive. Deleting them here also deletes them in iCloud."),
            ("\(homePath)/Library/Group Containers", "Shared App Data", "Data that apps share with each other, such as notes and messages."),
            ("\(homePath)/Library/Mail", "Mail", "Your email messages and attachments."),
            ("\(homePath)/Library/Messages", "Messages", "Your Messages history and attachments."),
            ("/System", "macOS System", "Part of macOS. Do not change it."),
            ("/bin", "macOS System", "Part of macOS. Do not change it."),
            ("/sbin", "macOS System", "Part of macOS. Do not change it."),
            ("/usr", "macOS System", "Part of macOS or of tools like Homebrew. Use the tool itself to remove things."),
            ("/private", "macOS System", "Part of macOS. Do not change it."),
            ("/Library", "System Library", "Shared files for all users and for macOS. Use the related app to remove things.")
        ]
    }

    private static func lockedTreeAssessment(_ path: String) -> SafetyAssessment? {
        for tree in lockedTrees where path == tree.path || path.hasPrefix(tree.path + "/") {
            return SafetyAssessment(
                level: .protected,
                category: tree.category,
                explanation: tree.explanation,
                relatedAppNames: [],
                suggestedTerminalCommand: nil
            )
        }
        if path.hasSuffix(".photoslibrary") || path.contains(".photoslibrary/") {
            return SafetyAssessment(
                level: .protected,
                category: "Photos Library",
                explanation: "Your photo library. Delete photos in the Photos app instead.",
                relatedAppNames: ["Photos"],
                suggestedTerminalCommand: nil
            )
        }
        return nil
    }

    private static func isInsidePersonalFolder(_ path: String) -> Bool {
        let personal = ["Desktop", "Documents", "Pictures", "Music", "Movies"].map { "\(homePath)/\($0)" }
        return personal.contains { path == $0 || path.hasPrefix($0 + "/") }
    }

    /// macOS shows the same user files at two places: `/Users/me/...` and
    /// `/System/Volumes/Data/Users/me/...` (the data volume, joined by firmlinks).
    /// A scan of `/System/Volumes/Data` gives the second form, so we turn it into
    /// the first one. Otherwise everything would look like part of `/System`.
    static let dataVolumePrefix = "/System/Volumes/Data"

    /// The path in the form the rest of the app uses: `~` expanded, no trailing
    /// slash, and the data volume prefix removed.
    static func canonicalPath(_ path: String) -> String {
        normalize(path)
    }

    private static func normalize(_ path: String) -> String {
        guard path != "/" else { return "/" }
        var cleaned = (path as NSString).expandingTildeInPath
        while cleaned.count > 1 && cleaned.hasSuffix("/") {
            cleaned.removeLast()
        }
        if cleaned == dataVolumePrefix {
            return "/"
        }
        if cleaned.hasPrefix(dataVolumePrefix + "/") {
            cleaned = String(cleaned.dropFirst(dataVolumePrefix.count))
        }
        return cleaned
    }
}

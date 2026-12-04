import Foundation

enum LaunchAtLoginService {
    static let label = "com.lyildiz.MacDiskCleaner"
    static let loginStartupFlag = "--login-startup"
    private static let firstSetupDefaultsKey = "MacDiskCleaner.didInitialLaunchAgentSetup"

    static var plistURL: URL {
        let agentsDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
        return agentsDir.appendingPathComponent("\(label).plist")
    }

    static var isLaunchedAtLogin: Bool {
        CommandLine.arguments.contains(loginStartupFlag)
    }

    static var isEnabled: Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    static func ensureDefaultEnabledOnFirstRun() {
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: firstSetupDefaultsKey) {
            try? setEnabled(true)
            defaults.set(true, forKey: firstSetupDefaultsKey)
        } else if isEnabled {
            try? setEnabled(true)
        }
    }

    static func setEnabled(_ enabled: Bool) throws {
        let fm = FileManager.default
        if enabled {
            guard let executablePath = resolveExecutablePath() else { return }
            let agentsDir = plistURL.deletingLastPathComponent()
            if !fm.fileExists(atPath: agentsDir.path) {
                try fm.createDirectory(at: agentsDir, withIntermediateDirectories: true)
            }

            let plistContent: [String: Any] = [
                "Label": label,
                "ProgramArguments": [executablePath, loginStartupFlag],
                "RunAtLoad": true,
                "KeepAlive": false,
                "ProcessType": "Interactive"
            ]

            let data = try PropertyListSerialization.data(
                fromPropertyList: plistContent,
                format: .xml,
                options: 0
            )
            try data.write(to: plistURL, options: .atomic)
        } else {
            if fm.fileExists(atPath: plistURL.path) {
                try fm.removeItem(at: plistURL)
            }
        }
    }

    private static func resolveExecutablePath() -> String? {
        let preferredAppExec = "/Applications/MacDiskCleaner.app/Contents/MacOS/MacDiskCleaner"
        if Bundle.main.bundlePath.hasSuffix(".app"),
           let execPath = Bundle.main.executablePath {
            return execPath
        }
        if FileManager.default.isExecutableFile(atPath: preferredAppExec) {
            return preferredAppExec
        }
        return Bundle.main.executablePath
    }
}

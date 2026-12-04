import CryptoKit
import Foundation

enum NcduInstallMethod: Sendable {
    case homebrew(String)
    case sourceBuild
    case unavailable
}

enum NcduInstallerError: LocalizedError {
    case noInstallMethodAvailable
    case commandFailed(String)
    case binaryVerificationFailed
    case checksumMismatch

    var errorDescription: String? {
        switch self {
        case .noInstallMethodAvailable:
            return "No tool was found to install ncdu automatically. The built-in macOS scan engine will be used instead."
        case .commandFailed(let detail):
            return "Could not finish installing ncdu: \(detail)"
        case .checksumMismatch:
            return "The downloaded ncdu file did not match the expected checksum, so it was not installed. The built-in scanner will be used."
        case .binaryVerificationFailed:
            return "ncdu was installed, but the program file could not be checked."
        }
    }
}

enum NcduInstallerService {
    /// SHA-256 of ncdu-1.22.tar.gz (same value as the MacPorts ncdu port).
    private static let expectedSourceSHA256 = "0ad6c096dc04d5120581104760c01b8f4e97d4191d6c9ef79654fa3c691a176b"

    static var managedBinDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport
            .appendingPathComponent("MacDiskCleaner", isDirectory: true)
            .appendingPathComponent("bin", isDirectory: true)
    }

    static var managedBinaryURL: URL {
        managedBinDirectory.appendingPathComponent("ncdu")
    }

    static func detectInstallMethod() -> NcduInstallMethod {
        let brewPaths = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
        if let brew = brewPaths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            return .homebrew(brew)
        }
        if FileManager.default.isExecutableFile(atPath: "/usr/bin/cc")
            && FileManager.default.isExecutableFile(atPath: "/usr/bin/make") {
            return .sourceBuild
        }
        return .unavailable
    }

    static func installNcdu(onStatus: @escaping @Sendable (String) -> Void) async throws -> String {
        if let existing = NcduScanner.resolveBinaryPath() {
            return existing
        }

        switch detectInstallMethod() {
        case .homebrew(let brewPath):
            onStatus("Downloading and installing ncdu with Homebrew...")
            try await runProcess(
                executable: brewPath,
                arguments: ["install", "ncdu"],
                environment: [
                    "HOMEBREW_NO_AUTO_UPDATE": "1",
                    "HOMEBREW_NO_INSTALL_CLEANUP": "1",
                    "NONINTERACTIVE": "1"
                ]
            )
        case .sourceBuild:
            try await buildAndInstallStandaloneNcdu(onStatus: onStatus)
        case .unavailable:
            throw NcduInstallerError.noInstallMethodAvailable
        }

        guard let resolved = NcduScanner.resolveBinaryPath() else {
            throw NcduInstallerError.binaryVerificationFailed
        }
        onStatus("ncdu is installed.")
        return resolved
    }

    private static func buildAndInstallStandaloneNcdu(
        onStatus: @escaping @Sendable (String) -> Void
    ) async throws {
        let fm = FileManager.default
        let tempWorkDir = fm.temporaryDirectory.appendingPathComponent("ncdu-build-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempWorkDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempWorkDir) }

        let archiveURL = tempWorkDir.appendingPathComponent("ncdu.tar.gz")
        let sourceURL = URL(string: "https://dev.yorhel.nl/download/ncdu-1.22.tar.gz")!

        onStatus("Downloading the ncdu package...")
        let (downloadedURL, _) = try await URLSession.shared.download(from: sourceURL)
        if fm.fileExists(atPath: archiveURL.path) {
            try fm.removeItem(at: archiveURL)
        }
        try fm.moveItem(at: downloadedURL, to: archiveURL)

        // Only build the source if it is exactly the file we expect.
        let archiveData = try Data(contentsOf: archiveURL)
        let digest = SHA256.hash(data: archiveData).map { String(format: "%02x", $0) }.joined()
        guard digest == expectedSourceSHA256 else {
            throw NcduInstallerError.checksumMismatch
        }

        onStatus("Unpacking and building the package...")
        try await runProcess(
            executable: "/usr/bin/tar",
            arguments: ["-xzf", archiveURL.path, "-C", tempWorkDir.path]
        )

        let extractedDir = tempWorkDir.appendingPathComponent("ncdu-1.22", isDirectory: true)
        let prefixDir = tempWorkDir.appendingPathComponent("prefix", isDirectory: true)

        try await runProcess(
            executable: "/bin/sh",
            arguments: ["./configure", "--prefix=\(prefixDir.path)"],
            currentDirectory: extractedDir
        )
        try await runProcess(
            executable: "/usr/bin/make",
            arguments: ["-j4"],
            currentDirectory: extractedDir
        )

        let builtBinary = extractedDir.appendingPathComponent("ncdu")
        try fm.createDirectory(at: managedBinDirectory, withIntermediateDirectories: true)
        if fm.fileExists(atPath: managedBinaryURL.path) {
            try fm.removeItem(at: managedBinaryURL)
        }
        try fm.copyItem(at: builtBinary, to: managedBinaryURL)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: managedBinaryURL.path)
    }

    private static func runProcess(
        executable: String,
        arguments: [String],
        currentDirectory: URL? = nil,
        environment: [String: String] = [:]
    ) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments
                if let currentDirectory {
                    process.currentDirectoryURL = currentDirectory
                }

                var env = ProcessInfo.processInfo.environment
                for (k, v) in environment {
                    env[k] = v
                }
                process.environment = env

                let errPipe = Pipe()
                let outPipe = Pipe()
                process.standardError = errPipe
                process.standardOutput = outPipe

                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: error)
                    return
                }

                let stderrData = errPipe.fileHandleForReading.readDataToEndOfFile()
                _ = outPipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()

                if process.terminationStatus == 0 {
                    continuation.resume(returning: ())
                } else {
                    let message = String(data: stderrData, encoding: .utf8)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? "Exit code \(process.terminationStatus)"
                    continuation.resume(throwing: NcduInstallerError.commandFailed(message))
                }
            }
        }
    }
}

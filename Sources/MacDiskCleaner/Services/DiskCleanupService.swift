import AppKit
import Foundation

enum DiskCleanupError: LocalizedError {
    case protectedPathLocked(String)
    case itemNotFound(String)

    var errorDescription: String? {
        switch self {
        case .protectedPathLocked(let path):
            return "This folder is protected and cannot be deleted: \(path)"
        case .itemNotFound(let path):
            return "File or folder not found: \(path)"
        }
    }
}

enum DiskCleanupService {
    static func currentVolumeStatus() -> VolumeStatus {
        let homeURL = FileManager.default.homeDirectoryForCurrentUser
        let keys: Set<URLResourceKey> = [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
            .volumeLocalizedNameKey
        ]
        guard let values = try? homeURL.resourceValues(forKeys: keys) else {
            return .placeholder
        }

        let total = Int64(values.volumeTotalCapacity ?? 0)
        let available: Int64
        if let important = values.volumeAvailableCapacityForImportantUsage, important > 0 {
            available = important
        } else {
            available = Int64(values.volumeAvailableCapacity ?? 0)
        }
        return VolumeStatus(
            totalBytes: total,
            availableBytes: available,
            volumeName: values.volumeLocalizedName ?? "your disk"
        )
    }

    static func deleteItem(
        at path: String,
        mode: DeletionMode,
        allowProtectedOverride: Bool = false
    ) throws {
        let expanded = (path as NSString).expandingTildeInPath
        // attributesOfItem does not follow symbolic links, so a broken link can still be removed.
        guard (try? FileManager.default.attributesOfItem(atPath: expanded)) != nil else {
            throw DiskCleanupError.itemNotFound(expanded)
        }

        let assessment = SafetyAdvisor.assess(path: expanded)
        if assessment.level == .protected && !allowProtectedOverride {
            throw DiskCleanupError.protectedPathLocked(expanded)
        }

        let url = URL(fileURLWithPath: expanded)
        switch mode {
        case .trash:
            var trashedURL: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &trashedURL)
        case .permanent:
            try FileManager.default.removeItem(at: url)
        }
    }

    static func cleanWatchedTarget(at path: String, mode: DeletionMode) throws -> Int {
        let expanded = (path as NSString).expandingTildeInPath
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: expanded, isDirectory: &isDir) else {
            return 0
        }

        guard SafetyAdvisor.canSchedule(path: expanded) else {
            throw DiskCleanupError.protectedPathLocked(expanded)
        }

        if !isDir.boolValue {
            try deleteItem(at: expanded, mode: mode)
            return 1
        }

        let dirURL = URL(fileURLWithPath: expanded, isDirectory: true)
        let children = try FileManager.default.contentsOfDirectory(
            at: dirURL,
            includingPropertiesForKeys: nil,
            options: []
        )

        var removedCount = 0
        for childURL in children where childURL.lastPathComponent != ".DS_Store" {
            // Skip anything inside that is locked (for example a .git folder or a link to a locked place).
            if SafetyAdvisor.assess(path: childURL.path).level == .protected {
                continue
            }
            switch mode {
            case .trash:
                var trashedURL: NSURL?
                try FileManager.default.trashItem(at: childURL, resultingItemURL: &trashedURL)
            case .permanent:
                try FileManager.default.removeItem(at: childURL)
            }
            removedCount += 1
        }
        return removedCount
    }

    static func revealInFinder(path: String) {
        let expanded = (path as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    static func openInTerminal(path: String) {
        let expanded = (path as NSString).expandingTildeInPath
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: expanded, isDirectory: &isDir)
        let dirPath = (exists && isDir.boolValue) ? expanded : (expanded as NSString).deletingLastPathComponent
        guard let terminalURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else {
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.open([URL(fileURLWithPath: dirPath)], withApplicationAt: terminalURL, configuration: configuration)
    }

    static func openTrashFolder() {
        let trashPath = (NSHomeDirectory() as NSString).appendingPathComponent(".Trash")
        NSWorkspace.shared.open(URL(fileURLWithPath: trashPath))
    }
}

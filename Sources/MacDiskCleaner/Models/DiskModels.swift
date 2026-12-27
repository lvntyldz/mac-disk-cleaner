import Foundation
import SwiftUI

enum SafetyLevel: String, CaseIterable, Identifiable, Sendable {
    case safe
    case caution
    case protected
    case neutral

    var id: String { rawValue }

    var title: String {
        switch self {
        case .safe:
            return "Safe"
        case .caution:
            return "Check First"
        case .protected:
            return "Locked"
        case .neutral:
            return "Other"
        }
    }

    /// Higher means stricter. Used to pick the safer result.
    var strictness: Int {
        switch self {
        case .safe: return 0
        case .neutral: return 1
        case .caution: return 2
        case .protected: return 3
        }
    }

    var symbolName: String {
        switch self {
        case .safe:
            return "checkmark.shield.fill"
        case .caution:
            return "exclamationmark.triangle.fill"
        case .protected:
            return "lock.shield.fill"
        case .neutral:
            return "folder.fill"
        }
    }

    var tintColor: Color {
        switch self {
        case .safe:
            return .green
        case .caution:
            return .orange
        case .protected:
            return .red
        case .neutral:
            return .blue
        }
    }
}

struct SafetyAssessment: Hashable, Sendable {
    let level: SafetyLevel
    let category: String
    let explanation: String
    let relatedAppNames: [String]
    let suggestedTerminalCommand: String?

    var isLockedByDefault: Bool {
        level == .protected
    }
}

struct DiskNode: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let path: String
    let isDirectory: Bool
    var diskSize: Int64
    var apparentSize: Int64
    var itemCount: Int
    let hasReadError: Bool
    var children: [DiskNode]

    var effectiveSize: Int64 {
        diskSize > 0 ? diskSize : apparentSize
    }

    static func == (lhs: DiskNode, rhs: DiskNode) -> Bool {
        lhs.id == rhs.id && lhs.diskSize == rhs.diskSize && lhs.children.count == rhs.children.count
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(diskSize)
    }
}

struct DeveloperTargetResult: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let path: String
    let iconName: String
    let assessment: SafetyAssessment
    var exists: Bool
    var diskSize: Int64
    var itemCount: Int
    var isScanning: Bool
    /// Set when the folder must not be deleted by this app. The user cleans it
    /// with this command instead (for example Docker's own prune command).
    var cleanCommand: String? = nil
    /// Set for a folder that comes from Schedules, not from the built-in list.
    /// Such a folder is emptied (its contents are removed), like the scheduled cleanup does.
    var scheduleRuleID: UUID? = nil

    var isCommandOnly: Bool { cleanCommand != nil }
    var isScheduledFolder: Bool { scheduleRuleID != nil }
}

enum DeletionMode: String, Codable, Sendable {
    case trash
    case permanent

    var title: String {
        switch self {
        case .trash:
            return "Move to Trash"
        case .permanent:
            return "Delete Permanently"
        }
    }
}

struct CleanupRecord: Identifiable, Codable, Sendable {
    var id = UUID()
    let timestamp: Date
    let name: String
    let originalPath: String
    let freedBytes: Int64
    let mode: DeletionMode
}

struct VolumeStatus: Sendable {
    let totalBytes: Int64
    let availableBytes: Int64
    var volumeName: String = "your disk"

    var usedBytes: Int64 {
        max(0, totalBytes - availableBytes)
    }

    var usedRatio: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1.0, max(0.0, Double(usedBytes) / Double(totalBytes)))
    }

    var remainingPercent: Int {
        guard totalBytes > 0 else { return 0 }
        let freeRatio = min(1.0, max(0.0, Double(availableBytes) / Double(totalBytes)))
        return Int((freeRatio * 100.0).rounded())
    }

    var healthLabel: String {
        if usedRatio >= 0.90 {
            return "Critically Full"
        } else if usedRatio >= 0.78 {
            return "Getting Full"
        } else {
            return "Healthy"
        }
    }

    var healthColor: Color {
        if usedRatio >= 0.90 {
            return .red
        } else if usedRatio >= 0.78 {
            return .orange
        } else {
            return .green
        }
    }

    static let placeholder = VolumeStatus(totalBytes: 500_000_000_000, availableBytes: 120_000_000_000)
}

enum ByteFormatting {
    static func string(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB, .useTB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: max(0, bytes))
    }

    static func compactGB(_ bytes: Int64) -> String {
        let gb = Double(max(0, bytes)) / 1_000_000_000.0
        if gb >= 1000 {
            return String(format: "%.1f TB", locale: .current, gb / 1000)
        }
        if gb >= 10 {
            return String(format: "%.0f GB", locale: .current, gb)
        }
        return String(format: "%.1f GB", locale: .current, gb)
    }
}

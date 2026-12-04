import Foundation

enum AutoCleanInterval: String, Codable, CaseIterable, Identifiable, Sendable {
    case daily
    case every3Days
    case weekly
    case biweekly
    case monthly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .daily:
            return "Every Day"
        case .every3Days:
            return "Every 3 Days"
        case .weekly:
            return "Weekly"
        case .biweekly:
            return "Every 2 Weeks"
        case .monthly:
            return "Monthly"
        }
    }

    var intervalSeconds: TimeInterval {
        switch self {
        case .daily:
            return 86_400
        case .every3Days:
            return 3 * 86_400
        case .weekly:
            return 7 * 86_400
        case .biweekly:
            return 14 * 86_400
        case .monthly:
            return 30 * 86_400
        }
    }
}

enum AutoCleanMinSizeOption: Int64, Codable, CaseIterable, Identifiable, Sendable {
    case anySize = 0
    case mb500 = 500_000_000
    case gb1 = 1_000_000_000
    case gb5 = 5_000_000_000
    case gb10 = 10_000_000_000

    var id: Int64 { rawValue }

    var title: String {
        switch self {
        case .anySize:
            return "Any Size"
        case .mb500:
            return "At Least 500 MB"
        case .gb1:
            return "At Least 1 GB"
        case .gb5:
            return "At Least 5 GB"
        case .gb10:
            return "At Least 10 GB"
        }
    }
}

struct AutoCleanRule: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var title: String
    var path: String
    var interval: AutoCleanInterval
    var minSizeBytes: Int64
    var deletionModeRaw: String
    var isEnabled: Bool
    var deferIfAppRunning: Bool
    var createdAt: Date
    var lastCleanedAt: Date?
    var lastStatusNote: String?
    var totalFreedBytes: Int64

    var deletionMode: DeletionMode {
        get { DeletionMode(rawValue: deletionModeRaw) ?? .trash }
        set { deletionModeRaw = newValue.rawValue }
    }

    var nextDueDate: Date {
        let anchor = lastCleanedAt ?? createdAt
        return anchor.addingTimeInterval(interval.intervalSeconds)
    }

    var isDueNow: Bool {
        isEnabled && Date() >= nextDueDate
    }
}

enum AutoCleanStore {
    private static var storageURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("MacDiskCleaner", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir.appendingPathComponent("autoclean_rules.json")
    }

    static func loadRules() -> [AutoCleanRule] {
        guard let data = try? Data(contentsOf: storageURL) else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([AutoCleanRule].self, from: data)) ?? []
    }

    static func saveRules(_ rules: [AutoCleanRule]) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(rules) else { return }
        try? data.write(to: storageURL, options: .atomic)
    }
}

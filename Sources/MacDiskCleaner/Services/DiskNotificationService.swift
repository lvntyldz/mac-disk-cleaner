import AppKit
import Foundation
import UserNotifications

@MainActor
final class DiskNotificationService: NSObject, UNUserNotificationCenterDelegate {
    static let shared = DiskNotificationService()

    var onNotificationClicked: (() -> Void)?

    private var monitorTimer: Timer?
    private var lastAlertedThresholdBucket: Int?

    private override init() {
        super.init()
    }

    private var canUseUserNotifications: Bool {
        Bundle.main.bundlePath.hasSuffix(".app") && Bundle.main.bundleIdentifier != nil
    }

    func configureAndNotifyOnStartup(status: VolumeStatus) {
        if canUseUserNotifications {
            let center = UNUserNotificationCenter.current()
            center.delegate = self
            center.requestAuthorization(options: [.alert, .sound, .badge]) { [weak self] granted, _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if granted {
                        self.deliverStartupNotification(status: status)
                    } else if self.remainingPercent(for: status) <= 10 {
                        self.showFallbackCriticalAlert(status: status)
                    }
                }
            }
        }

        lastAlertedThresholdBucket = thresholdBucket(for: remainingPercent(for: status))
        startPeriodicMonitoring()
    }

    func sendManualTestNotification(status: VolumeStatus) {
        guard canUseUserNotifications else { return }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { [weak self] granted, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if granted {
                    self.deliverStartupNotification(status: status, isManualTest: true)
                } else {
                    self.showFallbackCriticalAlert(status: status)
                }
            }
        }
    }

    private func startPeriodicMonitoring() {
        monitorTimer?.invalidate()
        monitorTimer = Timer.scheduledTimer(withTimeInterval: 900, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.evaluatePeriodicDiskThreshold()
            }
        }
    }

    private func evaluatePeriodicDiskThreshold() {
        let status = DiskCleanupService.currentVolumeStatus()
        let freePct = remainingPercent(for: status)
        guard let currentBucket = thresholdBucket(for: freePct) else {
            lastAlertedThresholdBucket = nil
            return
        }

        if let previous = lastAlertedThresholdBucket, currentBucket >= previous {
            return
        }

        lastAlertedThresholdBucket = currentBucket
        deliverLowSpaceThresholdNotification(status: status, freePercent: freePct)
    }

    func remainingPercent(for status: VolumeStatus) -> Int {
        guard status.totalBytes > 0 else { return 0 }
        let freeRatio = max(0.0, min(1.0, Double(status.availableBytes) / Double(status.totalBytes)))
        return Int((freeRatio * 100.0).rounded())
    }

    private func thresholdBucket(for freePercent: Int) -> Int? {
        let thresholds = [1, 3, 5, 10, 15]
        return thresholds.first(where: { freePercent <= $0 })
    }

    private func deliverStartupNotification(status: VolumeStatus, isManualTest: Bool = false) {
        guard canUseUserNotifications else { return }
        let freePct = remainingPercent(for: status)
        let freeStr = ByteFormatting.compactGB(status.availableBytes)
        let totalStr = ByteFormatting.compactGB(status.totalBytes)

        let content = UNMutableNotificationContent()
        if freePct <= 5 {
            content.title = "Critical Disk Warning: \(freePct)% Free Space Left!"
            content.body = "Only \(freeStr) is left on your disk (\(totalStr) total). Click to clean safe caches."
            content.sound = .defaultCritical
        } else if freePct <= 15 {
            content.title = "Disk Is Getting Full: \(freePct)% Free Space Left"
            content.body = "You have \(freeStr) free (\(totalStr) total). You can check your developer caches."
            content.sound = .default
        } else {
            content.title = isManualTest
                ? "Disk Notifications On: \(freePct)% Free Space Left"
                : "Welcome • \(freePct)% Free Space Left on Disk"
            content.body = "You have \(freeStr) free space on your \(totalStr) disk."
            content.sound = .default
        }

        let request = UNNotificationRequest(
            identifier: "disk-startup-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    private func deliverLowSpaceThresholdNotification(status: VolumeStatus, freePercent: Int) {
        guard canUseUserNotifications else { return }
        let freeStr = ByteFormatting.compactGB(status.availableBytes)

        let content = UNMutableNotificationContent()
        content.title = "Disk Warning: Free Space Dropped to \(freePercent)%!"
        content.body = "Only \(freeStr) of free space is left on your disk. Click to open the quick clean screen."
        content.sound = freePercent <= 5 ? .defaultCritical : .default

        let request = UNNotificationRequest(
            identifier: "disk-threshold-\(freePercent)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    func deliverAutoCleanSummaryNotification(cleanedTitles: [String], totalFreedBytes: Int64) {
        guard canUseUserNotifications, !cleanedTitles.isEmpty else { return }
        let freedStr = ByteFormatting.string(totalFreedBytes)
        let joined = cleanedTitles.joined(separator: ", ")

        let content = UNMutableNotificationContent()
        content.title = "Scheduled Cleanup: \(freedStr) Freed"
        content.body = "Scheduled rules ran: \(joined)"
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: "autoclean-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    private func showFallbackCriticalAlert(status: VolumeStatus) {
        let freePct = remainingPercent(for: status)
        let freeStr = ByteFormatting.compactGB(status.availableBytes)
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = freePct <= 5 ? .critical : .warning
        alert.messageText = "Disk Status: \(freePct)% Free Space Left"
        alert.informativeText = "You have \(freeStr) of free space on your disk. You can turn on notifications in System Settings > Notifications > Mac Disk Cleaner."
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        Task { @MainActor in
            DiskNotificationService.shared.onNotificationClicked?()
        }
        completionHandler()
    }
}

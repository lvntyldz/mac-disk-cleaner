import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var windowCloseObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let status = DiskCleanupService.currentVolumeStatus()
        if LaunchAtLoginService.isLaunchedAtLogin && status.remainingPercent > 10 {
            NSApp.setActivationPolicy(.accessory)
            DispatchQueue.main.async {
                for window in NSApp.windows where window.title == "Mac Disk Cleaner" {
                    window.close()
                }
            }
        } else {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
        }

        windowCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: nil,
            queue: .main
        ) { note in
            guard let closingWindow = note.object as? NSWindow,
                  closingWindow.title == "Mac Disk Cleaner" else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                let hasVisibleDashboard = NSApp.windows.contains {
                    $0.title == "Mac Disk Cleaner" && $0.isVisible
                }
                if !hasVisibleDashboard {
                    NSApp.setActivationPolicy(.accessory)
                    UpdateService.shared.installIfIdle()
                }
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            UpdateService.shared.installOnQuit()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

@main
struct MacDiskCleanerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var viewModel = AppViewModel()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("Mac Disk Cleaner", id: "main-window") {
            MainWindowView(viewModel: viewModel)
                .onAppear {
                    DiskNotificationService.shared.onNotificationClicked = {
                        NSApp.setActivationPolicy(.regular)
                        openWindow(id: "main-window")
                        NSApp.activate(ignoringOtherApps: true)
                    }
                }
        }
        .defaultSize(width: 1120, height: 720)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    Task { await UpdateService.shared.checkForUpdatesAndReport() }
                }
            }
            CommandGroup(replacing: .help) {
                Button("Mac Disk Cleaner on GitHub") {
                    NSWorkspace.shared.open(UpdateService.repositoryPage)
                }
            }
        }

        MenuBarExtra {
            MenuBarPanelView(viewModel: viewModel)
        } label: {
            let pct = viewModel.volumeStatus.remainingPercent
            HStack(spacing: 4) {
                Image(systemName: pct <= 10 ? "exclamationmark.triangle.fill" : "internaldrive.fill")
                Text("\(pct)% • \(ByteFormatting.compactGB(viewModel.volumeStatus.availableBytes))")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
            }
        }
        .menuBarExtraStyle(.window)
    }
}

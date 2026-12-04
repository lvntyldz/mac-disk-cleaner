# Mac Disk Cleaner

A small (~1.7 MB) macOS app to see what uses your disk space and clean it. It combines the speed of `ncdu` with a native **SwiftUI** interface, a **menu bar** icon, a **Smart Safety Guide** and **scheduled auto cleaning**.

---

## Main Features

### 1. Menu Bar + Desktop Window
- **Live menu bar icon (`MenuBarExtra`):** Always shows your free disk space as a percentage and in GB (`18% • 92 GB`). When free space drops to `10%` or less, the icon changes to a warning icon.
- **Quick summary panel:** Click the menu bar icon to see disk health, the top 4 developer caches that use the most space, your active Auto Clean rules, quick scan shortcuts and a **one-click safe cache cleanup** button.
- **Runs quietly in the background:** If you close the main window, the app keeps running in the menu bar. It does not fill up your Dock.

### 2. Start at Login & Free Space Alerts
- **Start at login (`LaunchAgent`):** After you install it once, the app starts in the menu bar every time you log in. You can turn this on or off with one switch in the menu bar panel.
- **Disk summary at login:** Every time your Mac starts, you get a notification with your free space (*"18% Free Space Left"*, *"5% Free Space Left!"* and so on).
- **Alert levels:** While you work, the app sends a macOS notification when free space drops below **`15%`, `10%`, `5%`, `3%` or `1%`**. Click the notification to go straight to the cleanup screen.

### 3. Auto Clean for Folders (Scheduler)
- **Watch any folder:** Pick folders and the app cleans them automatically **Every Day**, **Every 3 Days**, **Weekly**, **Every 2 Weeks** or **Monthly**.
- **Ready-made developer rules:** Add rules with one click: `Xcode DerivedData (Weekly)`, `JetBrains Caches (Monthly)`, `Claude VM (Monthly)`, `Homebrew Cache (Every 2 Weeks)` and `npm Cache (Monthly)`. You can also add any folder from the `ncdu Disk Explorer` or `Quick Scan` screens with one click.
- **Minimum size rule:** Choose *"Any Size"*, *"At Least 500 MB"*, *"At Least 1 GB"*, *"At Least 5 GB"* or *"At Least 10 GB"*, so small caches are not deleted for no reason.
- **Waits for open apps:** For example, if it is time to clean `DerivedData` but **Xcode** is open, the app does not break your build. It waits until Xcode is closed.
- **Keeps the folder itself:** The app does not delete the watched folder. It only removes what is inside, and tells you how much space you got back with a macOS notification.

### 4. Smart Safety Guide (`SafetyAdvisor`)
The app does not only look at folder size. It also checks **what happens if you delete the folder**, and puts it into one of 3 safety levels. If a related app is open right now, it shows a live warning.

| Label | Meaning | Example Folders |
| :--- | :--- | :--- |
| **Safe** *(Green)* | Temporary caches and build files. You do not lose any data. They are created again when needed. | `Xcode/DerivedData`, `Xcode/iOS DeviceSupport`, `Caches/JetBrains`, `Claude/vm_bundles`, `node_modules`, `Homebrew`, `npm`, `Yarn`, `pnpm`, `Gradle`, `CocoaPods` |
| **Caution** *(Orange)* | Check what is inside first, or clean it with the suggested command. | `Xcode/Archives`, `CoreSimulator/Devices`, `com.docker.docker` (with a `docker system prune -a` suggestion), `~/Downloads`, folders inside `Application Support` |
| **Risky • Locked** *(Red)* | App databases, login sessions and system folders. They are **locked by default** so you cannot delete them by mistake. | `~/Library/Containers`, `.git`, `~/.ssh`, `~/.gnupg`, `~/Documents`, `~/Desktop`, `/System`, `/Applications` |

### 5. Developer Quick Scan
You do not need to wait for a full disk scan. The app scans 13 common developer cache folders (`Xcode`, `Simulator`, `JetBrains`, `Claude VM`, `npm`, `Yarn`, `pnpm`, `Homebrew`, `Gradle`, `CocoaPods`, `Docker`) at the same time with `ncdu`. With one click you can select only the **Safe** ones and clean them.

### 6. `ncdu` Disk Explorer & Space Map (Treemap)
- **`ncdu` JSON engine + automatic install:** If `ncdu` is not installed, you do not need to open the Terminal. The app installs it in the background when it starts: with `brew install ncdu` if you have Homebrew, or by building it from the official source into `~/Library/Application Support/MacDiskCleaner/bin/ncdu`. While it installs, or if you are offline, a built-in **macOS backup scan engine** is used, so scanning always works.
- **3 view modes:** *List + Map (Split)*, *List Only* and *Space Map (Treemap)*.
- **Fast folder browsing:** Double-click to go into folders without scanning again. Use the path bar (breadcrumb) to go back. You can also search and filter by safety level.
- **Cleanup Basket:** Add items from different folders to a basket, see the total space you will get back, and clean them all at once.

### 7. Trash First & Cleanup History
- **macOS Trash:** By default, the app does not use `rm -rf`. It moves files to the macOS **Trash**, so you can get them back from Finder if you need to. There is also a **Delete Permanently** option, which asks you to confirm first.
- **Cleanup History:** Shows how much disk space you freed during this session, from both manual and automatic cleanups.

---

## Requirements
- **macOS 14.0 (Sonoma)** or later *(You do not need to install anything else. The app installs and manages `ncdu` for you.)*

---

## Install and Run

To build the app, install it to `/Applications/MacDiskCleaner.app` and set it up to start at login (`LaunchAgent`):

```bash
bash scripts/build-app.sh
open /Applications/MacDiskCleaner.app
```

To open the project in Xcode:

```bash
open Package.swift
```

---

## Project Structure

```text
Sources/MacDiskCleaner/
├── MacDiskCleanerApp.swift          # App entry point, Window + MenuBarExtra lifecycle
├── Models/
│   ├── DiskModels.swift             # Disk nodes, safety levels and volume status models
│   └── AutoCleanModels.swift        # Auto Clean rules and saving them as JSON
├── Services/
│   ├── NcduScanner.swift            # Runs ncdu -0xo-, reads its JSON, and the backup scan engine
│   ├── NcduInstallerService.swift   # Installs ncdu automatically (Homebrew or build from source)
│   ├── SafetyAdvisor.swift          # Smart Safety Guide rules and open app detection
│   ├── DiskCleanupService.swift     # Trash, permanent delete, folder emptying and free space check
│   ├── LaunchAtLoginService.swift   # Start at login with ~/Library/LaunchAgents
│   └── DiskNotificationService.swift# Login and free space level (15%/10%/5%/3%/1%) notifications
├── ViewModels/
│   └── AppViewModel.swift           # Shared app state, basket and Auto Clean scheduler
└── Views/
    ├── MainWindowView.swift         # Main window, sidebar and cleanup history
    ├── QuickCleanView.swift         # Developer Quick Scan screen
    ├── AutoCleanView.swift          # Auto Clean screen
    ├── ExplorerView.swift           # ncdu Disk Explorer, filters, inspector and Cleanup Basket
    ├── TreemapView.swift            # Interactive Space Map (Treemap) view
    └── MenuBarPanelView.swift       # Menu bar summary and control panel
```

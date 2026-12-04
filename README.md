# Mac Disk Cleaner

A small (~1.7 MB) macOS app to see what uses your disk space and clean it. It combines the speed of `ncdu` with a native **SwiftUI** interface, a **menu bar** icon, a **Smart Safety Guide** and **scheduled auto cleaning**.

---

## Main Features

### 1. Menu Bar + Desktop Window
- **Live menu bar icon (`MenuBarExtra`):** Always shows your free disk space as a percentage and in GB (`18% • 92 GB`). When free space drops to `10%` or less, the icon changes to a warning icon.
- **Quick summary panel:** Click the menu bar icon to see disk health, the top 4 developer caches that use the most space, your active schedules and a **one-click safe cache cleanup** button.
- **Runs quietly in the background:** If you close the main window, the app keeps running in the menu bar. It does not fill up your Dock.

### 2. Start at Login & Free Space Alerts
- **Start at login (`LaunchAgent`):** After you install it once, the app starts in the menu bar every time you log in. You can turn this on or off with one switch in the menu bar panel.
- **Disk summary at login:** Every time your Mac starts, you get a notification with your free space (*"18% Free Space Left"*, *"5% Free Space Left!"* and so on).
- **Alert levels:** While you work, the app sends a macOS notification when free space drops below **`15%`, `10%`, `5%`, `3%` or `1%`**. Click the notification to go straight to the cleanup screen.

### 3. Schedules (Automatic Cleaning)
- **Watch any folder:** Pick folders and the app cleans them automatically **Every Day**, **Every 3 Days**, **Weekly**, **Every 2 Weeks** or **Monthly**.
- **Ready-made developer rules:** Add rules with one click: `Xcode DerivedData (Weekly)`, `JetBrains Caches (Monthly)`, `Claude VM (Monthly)`, `Homebrew Cache (Every 2 Weeks)` and `npm Cache (Monthly)`. You can also add any folder from the `Explore Disk` or `Clean Up` screens with one click.
- **Minimum size rule:** Choose *"Any size"*, *"Over 500 MB"*, *"Over 1 GB"*, *"Over 5 GB"* or *"Over 10 GB"*, so small caches are not deleted for no reason.
- **Waits for open apps:** For example, if it is time to clean `DerivedData` but **Xcode** is open, the app does not break your build. It waits until Xcode is closed.
- **Keeps the folder itself:** The app does not delete the watched folder. It only moves what is inside to the Trash, and tells you how much space you got back with a macOS notification.
- **Always uses the Trash:** Scheduled cleanups never delete files permanently. Locked items inside a watched folder are skipped.
- **Your personal folders are never scheduled:** Folders inside `Documents`, `Desktop`, `Pictures`, `Music` and `Movies` cannot be cleaned on a schedule.

### 4. Smart Safety Guide (`SafetyAdvisor`)
The app does not only look at folder size. It also checks **what happens if you delete the folder**, and puts it into one of 3 safety levels. If a related app is open right now, it shows a live warning. Symbolic links are followed, so a link cannot be used to get around a lock.

| Label | Meaning | Example Folders |
| :--- | :--- | :--- |
| **Safe** *(Green)* | Temporary caches and build files. You do not lose any data. They are created again when needed. | `Xcode/DerivedData`, `Xcode/iOS DeviceSupport`, `Caches/JetBrains`, `Claude/vm_bundles`, `node_modules`, `Homebrew`, `npm`, `Yarn`, `pnpm`, `Gradle`, `CocoaPods` |
| **Check First** *(Orange)* | Check what is inside first, or clean it with the suggested command. | `Xcode/Archives`, `CoreSimulator/Devices`, `com.docker.docker` (with a `docker system prune -a` suggestion), `~/Downloads`, folders inside `Application Support`, files inside `~/Documents`, `~/Desktop`, `~/Pictures`, `~/Music`, `~/Movies` |
| **Locked** *(Red)* | Keys, passwords, app data and system folders. They are **locked** so you cannot delete them by mistake. For most of them, **everything inside is locked too**. | `~/.ssh`, `~/.gnupg`, `~/Library/Keychains`, `~/Library/Preferences`, iCloud Drive, Mail, Messages, the Photos library, app data in `~/Library/Containers`, anything inside a `.git` folder, `/System`, `/usr`, `/Library`. The folders `~/Documents`, `~/Desktop` and `/Applications` themselves are also locked. |

### 5. Clean Up (Developer Caches)
You do not need to wait for a full disk scan. The app scans 13 common developer cache folders (`Xcode`, `Simulator`, `JetBrains`, `Claude VM`, `npm`, `Yarn`, `pnpm`, `Homebrew`, `Gradle`, `CocoaPods`, `Docker`) at the same time with `ncdu`. With one click you can select only the **Safe** ones and clean them.

### 6. Explore Disk (List and Map)
- **`ncdu` JSON engine + automatic install:** If `ncdu` is not installed, you do not need to open the Terminal. The app installs it in the background when it starts: with `brew install ncdu` if you have Homebrew, or by building it from the official source into `~/Library/Application Support/MacDiskCleaner/bin/ncdu`. The downloaded source is checked with a SHA-256 checksum before it is built. While it installs, or if you are offline, a built-in **macOS backup scan engine** is used, so scanning always works.
- **2 views:** a sorted *List*, and a *Map* that shows each folder as a box sized by how much space it uses.
- **Fast folder browsing:** Double-click to go into folders without scanning again. Use the path bar (breadcrumb) to go back. You can also search and filter by safety level.
- **Selection:** Tick items in different folders, see the total space you will get back, and clean them all at once.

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
│   └── AutoCleanModels.swift        # Schedule rules and saving them as JSON
├── Services/
│   ├── NcduScanner.swift            # Runs ncdu -0xo-, reads its JSON, and the backup scan engine
│   ├── NcduInstallerService.swift   # Installs ncdu automatically (Homebrew or build from source)
│   ├── SafetyAdvisor.swift          # Smart Safety Guide rules and open app detection
│   ├── DiskCleanupService.swift     # Trash, permanent delete, folder emptying and free space check
│   ├── LaunchAtLoginService.swift   # Start at login with ~/Library/LaunchAgents
│   └── DiskNotificationService.swift# Login and free space level (15%/10%/5%/3%/1%) notifications
├── ViewModels/
│   └── AppViewModel.swift           # Shared app state, selection and schedule timer
└── Views/
    ├── MainWindowView.swift         # Main window, sidebar and History screen
    ├── QuickCleanView.swift         # Clean Up screen
    ├── AutoCleanView.swift          # Schedules screen
    ├── ExplorerView.swift           # Explore Disk screen, details panel and selection
    ├── TreemapView.swift            # Map view (treemap)
    └── MenuBarPanelView.swift       # Menu bar summary and control panel
```

---

## License

[MIT](LICENSE)

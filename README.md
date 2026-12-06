# Mac Disk Cleaner

A small (~1.7 MB) macOS app that shows what uses your disk space and helps you clean it safely. It uses `ncdu` for fast scans and has a native SwiftUI window and a menu bar icon.

![Clean Up screen](docs/screenshots/clean-up.png)

| Explore Disk (List) | Explore Disk (Map) |
| :---: | :---: |
| ![Explore Disk list view](docs/screenshots/explore-list.png) | ![Explore Disk map view](docs/screenshots/explore-map.png) |
| **Schedules** | **Menu Bar Panel** |
| ![Schedules screen](docs/screenshots/schedules.png) | ![Menu bar panel](docs/screenshots/menu-bar.png) |

## Features

- **Clean Up:** Finds common developer caches (Xcode, Simulator, JetBrains, npm, Yarn, pnpm, Homebrew, Gradle, CocoaPods, Docker, Claude VM) and cleans the safe ones with one click.
- **Build Cleaner:** Pick a projects folder and find compiled build outputs from any ecosystem (Maven `target/`, Gradle `build/`, .NET `bin/` + `obj/`, Rust `target/`, SPM `.build/`, Node `dist/` + `.next/`, Python `__pycache__`, Elixir `_build/`, CMake, Unity…). Every find is verified against project files (`pom.xml`, `Cargo.toml`, `*.csproj`…) and content signatures (`maven-status/`, `CACHEDIR.TAG`…), so a folder that merely shares a name with a build output is never offered for deletion.
- **Explore Disk:** Scan any folder and see it as a sorted list or a map. Search, filter, select items from different folders and clean them together.
- **Schedules:** Clean folders automatically (daily to monthly), only when they are bigger than a size you choose. If a related app (for example Xcode) is open, the app waits.
- **Menu bar:** Shows your free space all the time and has a quick cleanup button. The app can start at login.
- **Alerts:** Sends a notification when free space drops below 15%, 10%, 5%, 3% or 1%.
- **Trash first:** Files go to the macOS Trash, so you can get them back. Permanent delete always asks first.
- **Updates itself:** The app checks GitHub for new versions, downloads them and installs them when you are not using it (or when you quit). You can also use **Check for Updates** in the menu bar.

## Safety Labels

Every folder gets one of 3 labels. Symbolic links are followed, so a link cannot get around a lock.

| Label | Meaning | Examples |
| :--- | :--- | :--- |
| **Safe** | Caches and build files. They come back when needed. | `DerivedData`, `node_modules`, npm, Homebrew, Gradle |
| **Check First** | Look inside before you delete. | `Xcode/Archives`, Docker, `~/Downloads`, files in `Documents` or `Desktop` |
| **Locked** | Cannot be deleted, and everything inside is locked too. | `~/.ssh`, Keychains, Preferences, iCloud Drive, Mail, Photos library, `.git`, `/System` |

Your personal folders (`Documents`, `Desktop`, `Pictures`, `Music`, `Movies`) can never be cleaned on a schedule.

## Install

Needs **macOS 14 (Sonoma)** or later. Works on Apple Silicon and Intel Macs.

1. Download `MacDiskCleaner-x.y.z.zip` from the [latest release](https://github.com/lvntyldz/mac-disk-cleaner/releases/latest).
2. Unzip it and move `MacDiskCleaner.app` to your `Applications` folder.
3. Open it. The app is not notarized by Apple, so macOS says it is from an *unidentified developer* the first time. To open it:
   - Go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**, or
   - run this once in the Terminal:

     ```bash
     xattr -dr com.apple.quarantine /Applications/MacDiskCleaner.app
     ```

### Build from source

To build it yourself and install it to `/Applications`:

```bash
bash scripts/build-app.sh
open /Applications/MacDiskCleaner.app
```

If `ncdu` is missing, the app installs it for you: with Homebrew if you have it, or from the official source (checked with SHA-256). Until then, a built-in scan engine is used.

## License

[MIT](LICENSE)

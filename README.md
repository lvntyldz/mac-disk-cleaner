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
- **Explore Disk:** Scan any folder and see it as a sorted list or a map. Search, filter, select items from different folders and clean them together.
- **Schedules:** Clean folders automatically (daily to monthly), only when they are bigger than a size you choose. If a related app (for example Xcode) is open, the app waits.
- **Menu bar:** Shows your free space all the time and has a quick cleanup button. The app can start at login.
- **Alerts:** Sends a notification when free space drops below 15%, 10%, 5%, 3% or 1%.
- **Trash first:** Files go to the macOS Trash, so you can get them back. Permanent delete always asks first.

## Safety Labels

Every folder gets one of 3 labels. Symbolic links are followed, so a link cannot get around a lock.

| Label | Meaning | Examples |
| :--- | :--- | :--- |
| **Safe** | Caches and build files. They come back when needed. | `DerivedData`, `node_modules`, npm, Homebrew, Gradle |
| **Check First** | Look inside before you delete. | `Xcode/Archives`, Docker, `~/Downloads`, files in `Documents` or `Desktop` |
| **Locked** | Cannot be deleted, and everything inside is locked too. | `~/.ssh`, Keychains, Preferences, iCloud Drive, Mail, Photos library, `.git`, `/System` |

Your personal folders (`Documents`, `Desktop`, `Pictures`, `Music`, `Movies`) can never be cleaned on a schedule.

## Install

Needs **macOS 14 (Sonoma)** or later. Build and install to `/Applications`:

```bash
bash scripts/build-app.sh
open /Applications/MacDiskCleaner.app
```

If `ncdu` is missing, the app installs it for you: with Homebrew if you have it, or from the official source (checked with SHA-256). Until then, a built-in scan engine is used.

## License

[MIT](LICENSE)

# Gleam

A native macOS cleaner and maintenance app in SwiftUI, with a CleanMyMac-style design: each tool has its own colour gradient, a glass orb, and a round action button.

## Features

| Tool | What it does |
| --- | --- |
| **Smart Care** | Runs Cleanup, Speed, Applications and Clutter scans together, then cleans the junk with one click. |
| **System Junk** | App caches, logs, developer caches (Homebrew, npm, pnpm, Yarn, pip, Bun, Gradle, Cargo, Go, CocoaPods, JetBrains), Xcode junk (DerivedData, device support, simulator caches), **unused `node_modules`**, Mail attachments, Trash. |
| **Performance** | Maintenance tasks (free RAM, flush DNS, reset Quick Look, rebuild Launch Services, reindex Spotlight, thin Time Machine snapshots). Turn launch agents and daemons on/off, or remove your own. |
| **Uninstaller** | Every app with its size and when you last opened it. Uninstall removes the app plus its leftovers in `~/Library`; Reset removes only the leftovers. |
| **Space Lens** | Donut chart and size bars of any folder; click to drill in and remove things on the spot. |
| **Large & Old Files** | Files over 50 MB / 100 MB / 500 MB / 1 GB, filtered by how long since you last used them and grouped by kind. |
| **Duplicates** | Identical files, matched by size, then a quick hash, then a full SHA-256. The oldest copy is kept automatically. |
| **Menu bar** | CPU, memory, disk and battery rings, Trash size, Empty Trash, Free Up RAM. |

## Safety

- Everything goes **to the Trash** by default, so you can undo it. Settings has a switch for permanent deletion.
- `Remover.isSafe` refuses whole folders like `~/Library` or `~/Documents`, and anything outside your home folder except `.app` bundles in `/Applications`.
- Apple apps and Gleam itself can't be uninstalled. Large files and duplicates start unselected or keep one copy. Permanent deletes always ask first.
- Admin tasks go through the standard macOS password dialog (`osascript … with administrator privileges`). Gleam never sees your password.

## Requirements

- macOS 14 or later
- Swift 5.9+ toolchain. Xcode Command Line Tools are enough; full Xcode is not needed.

## Build and run

```bash
scripts/build-app.sh          # release build -> dist/Gleam.app (also makes the icon)
open dist/Gleam.app
```

For a quick debug run without bundling: `swift run`.

The build uses `-j 2` to keep memory use low; set `JOBS=8 scripts/build-app.sh` to go faster.

To install, drag `dist/Gleam.app` to `/Applications`. Then give it **Full Disk Access** (System Settings → Privacy & Security). Without it Gleam can't see Mail, Safari, some containers or the Trash. The app is ad-hoc signed, so macOS asks again for Full Disk Access after each rebuild.

## Footprint

- About 35 MB of memory at idle, and about 0% CPU. Nothing animates unless a scan is running.
- Scans run on background threads and keep only results. Space Lens keeps at most 32 measured folders.

## Layout

```
Sources/Gleam/
  App/        GleamApp (window, menu bar, settings), AppStore
  Core/       FileScan, Remover (the only code that deletes), Shell, SystemMonitor, Support
  Scanners/   JunkScanner, LargeFileScanner, DuplicateFinder, AppScanner, LaunchItems
  Features/   one file per tool: model + view
  UI/         Theme (per-tool colours), Components, RootView/Sidebar, MenuBarView, SettingsView
scripts/      build-app.sh, make-icon.swift
```

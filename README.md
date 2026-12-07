<div align="center">

<img src="Resources/AppIcon.png" width="112" alt="Gleam icon">

# Gleam

**A native macOS cleaner, written in SwiftUI.**
It clears junk, uninstalls apps cleanly, maps your disk and finds duplicates, at about 35 MB of memory.

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-8a5cf6?logo=apple&logoColor=white)
![Swift 5.9](https://img.shields.io/badge/Swift-5.9-f05138?logo=swift&logoColor=white)
![No Xcode needed](https://img.shields.io/badge/Xcode-not%20required-34c759)
![Idle CPU ~0%](https://img.shields.io/badge/idle%20CPU-~0%25-0ea5e9)

<img src="docs/screenshots/smart-care.webp" width="860" alt="Smart Care home screen">

</div>

---

## Highlights

- **One-click Smart Care**: scans for junk, background items, unused apps and large files together, then cleans the junk with one button.
- **Safe by default**: everything goes to the Trash, so you can undo it. Gleam refuses to touch protected folders and never looks inside your Photos or Music libraries.
- **Built for developers**: it finds Xcode DerivedData, simulator caches, Homebrew/npm/pnpm/Yarn/pip/Cargo/Go/Gradle caches, Docker images and volumes, and `node_modules`, virtual environments and Rust builds you haven't touched in a month.
- **Organizer**: your own rules for keeping Downloads and Desktop tidy. Preview, undo, and an optional automatic mode that sorts new files as they arrive.
- **Light**: about 35 MB of memory and about 0% CPU when idle. Nothing animates unless a scan is running.
- **One look per tool**: each tool has its own colour gradient, a glass orb and a round action button.

## Tour

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/scanning.webp" alt="Smart Care scanning"></td>
    <td width="50%"><img src="docs/screenshots/smart-care-results.webp" alt="Smart Care results"></td>
  </tr>
  <tr>
    <td align="center"><b>Smart Care</b>: four scans run together</td>
    <td align="center">…with a summary of what it found</td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/system-junk.webp" alt="System Junk"></td>
    <td><img src="docs/screenshots/performance.webp" alt="Performance"></td>
  </tr>
  <tr>
    <td align="center"><b>System Junk</b>: review every category before cleaning</td>
    <td align="center"><b>Performance</b>: maintenance tasks and background items</td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/uninstaller.webp" alt="Uninstaller"></td>
    <td><img src="docs/screenshots/space-lens.webp" alt="Space Lens"></td>
  </tr>
  <tr>
    <td align="center"><b>Uninstaller</b>: an app plus every leftover file</td>
    <td align="center"><b>Space Lens</b>: see what takes up space and drill in</td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/large-files.webp" alt="Large and Old Files"></td>
    <td valign="middle">
      <b>Large &amp; Old Files</b>: files over 50 MB–1 GB, filtered by when you last used them and grouped by kind. Nothing is selected until you pick it.
      <br><br>
      <sub>File names are blurred in the screenshots.</sub>
    </td>
  </tr>
</table>

## Features

| Tool | What it does |
| --- | --- |
| **Smart Care** | Runs Cleanup, Speed, Applications and Clutter scans together, then cleans the junk with one click. |
| **System Junk** | App caches, logs, developer caches (Homebrew, npm, pnpm, Yarn, pip, Bun, Gradle, Cargo, Go, CocoaPods, JetBrains), Xcode junk (DerivedData, device support, simulator caches), **unused `node_modules`**, Python virtual environments and Rust `target` folders of idle projects, old iPhone/iPad backups (never preselected) and `.ipsw` update files, Mail attachments, Trash. |
| **Privacy** | Browsing history, cookies, visited links, address-bar suggestions and caches for Safari, Chrome, Arc, Brave, Edge, Vivaldi and Firefox (every profile), plus macOS recent-items lists. Only caches start selected; passwords, bookmarks, saved cards and open tabs are never touched. Asks to quit a browser before clearing its files. |
| **Performance** | Live memory per app (an app plus all its helpers, like Force Quit), background processes such as dev servers with their command lines, RAM breakdown, swap and memory pressure, with Quit, Force Quit and Stop. Maintenance tasks (free RAM, flush DNS, reset Quick Look, rebuild Launch Services, reindex Spotlight, thin Time Machine snapshots), plus Docker cleanup when Docker, OrbStack or Colima is running: unused images, build cache and unused volumes, with the space each frees. Volumes hold data, so they're never preselected and ask before running. Turn launch agents and daemons on or off, or remove your own. |
| **Uninstaller** | Every app with its size and when you last opened it. Uninstall removes the app plus its leftovers in `~/Library`; Reset removes only the leftovers. |
| **Extensions** | Finder, Safari, Quick Look, Spotlight and share extensions apps installed, with an on/off switch each, plus settings panes, internet plug-ins, screen savers and input methods. |
| **Space Lens** | A donut chart and size bars for any folder; click to drill in and remove things on the spot. |
| **Large & Old Files** | Files over 50 MB / 100 MB / 500 MB / 1 GB, filtered by how long since you last used them and grouped by kind. |
| **Duplicates** | Identical files, matched by size, then a quick hash of both ends, then a full SHA-256. The oldest copy is kept automatically. |
| **Organizer** | Sorts the top of Downloads, Desktop or any folder into subfolders by file type or name, tidies loose folders, and moves old installers and archives to the Trash. Shows every move first, can undo it, and can run by itself when new files land. Optionally asks an AI model (Antigravity, Claude, or any OpenAI-compatible endpoint, local Ollama included) where unmatched files belong. |
| **In the background** | Notices when you drag an app to the Trash yourself and offers to remove the files it left in `~/Library`. Warns when the disk is almost full, and when memory runs low it names the app using the most. Each can be turned off in Settings. |
| **Menu bar** | CPU, memory, disk and battery rings, Trash size, Empty Trash, Free Up RAM. |

## Install

Requirements: macOS 14 or later, and a Swift 5.9+ toolchain. The Xcode Command Line Tools are enough; full Xcode is not needed.

```bash
git clone https://github.com/bereket-09/gleam.git
cd gleam
scripts/make-signing-cert.sh   # once: creates a local code-signing certificate
scripts/build-app.sh           # release build -> dist/Gleam.app
open dist/Gleam.app
```

To keep it, drag `dist/Gleam.app` to `/Applications`.

### Full Disk Access

Gleam needs **Full Disk Access** to see Mail, Safari, app containers and the Trash. Without it, those parts of the scan are skipped and Gleam shows a banner.

1. Open **System Settings → Privacy & Security → Full Disk Access** (the banner's **Open Settings** button goes there).
2. Click **+**, pick `Gleam.app`, and turn it on.
3. When macOS asks, click **Quit & Reopen**. The grant only takes effect after Gleam restarts.

### Why the signing certificate?

macOS ties privacy permissions to an app's code signature. An ad-hoc signed build gets a new signature every time you rebuild, so macOS would forget Full Disk Access and ask again on every launch.

`scripts/make-signing-cert.sh` creates a self-signed **Gleam Local Signing** certificate in your login keychain, once. `build-app.sh` signs every build with it, so the signature stays the same and the permission sticks. If the certificate is missing, the build falls back to ad-hoc signing and prints a warning.

## Organizer

Rules live in `~/Library/Application Support/Gleam/organizer.json`, and you edit them in the app. Each rule looks at the top level of one folder and says which items it picks (file types, a name prefix, files or folders, older than N days) and what happens to them (move to a folder, or move to the Trash). The first rule that fits an item wins.

- **Preview first.** The Organizer lists every item, the rule that matched it, and where it will go. Nothing moves until you click Organize, and Undo puts it all back, including anything sent to the Trash.
- **Automatic mode** is off by default and set per folder. When it's on, Gleam watches that folder while it runs (kqueue, no polling). It waits until a file has been quiet for 10 seconds, so downloads in progress are left alone, and posts one notification per run.
- **Safe moves.** Names never clash: an existing `report.pdf` turns the new one into `report (1).pdf`. Partial downloads (`.crdownload`, `.part`, `.download`) and folders that other rules sort into are skipped. Moves stay inside your home folder and follow the same protected-folder rules as deleting.
- The starting rules sort Downloads into Images, Documents, Books, Data, Code, Design, Captures, 3D Models, Diagrams, Disk Images, Archives, Installers, Audio, Video and Folders. They also file Desktop screenshots into `~/Pictures/Screenshots`, and trash installers after 30 days and archives after 60.

### Sort with AI (optional)

Files that no rule matches can be sorted by a language model. It is off by default; turn it on in **Settings → AI** and pick a provider:

| Provider | How it connects |
| --- | --- |
| **Antigravity** | Runs the `agy` CLI that ships with Google Antigravity, using your Antigravity sign-in. Gleam never sees a key. |
| **Anthropic** | Claude through the Messages API, with your API key. |
| **OpenAI-compatible** | Any `/chat/completions` endpoint: OpenAI, OpenRouter, Groq, LM Studio, or a local Ollama (`http://localhost:11434/v1`, no key). |

**Save & Test** checks the connection. API keys are stored in the macOS Keychain, not in preferences.

- **Only file names are sent**, plus the names of the folder's existing subfolders. File contents never leave the Mac. With a local model (Ollama, LM Studio), nothing leaves the Mac at all.
- AI suggestions are listed separately, each with a checkbox, and move only when you click Organize. Undo works the same as for rule moves.
- AI moves always stay inside the folder being organized and never send anything to the Trash. Folder names the model returns are cleaned (no `/`, `:` or leading dots), so a file named to trick the model can't steer files elsewhere.
- Small local models (about 2B parameters) guess poorly. Use a 7B+ model or a hosted one for useful results.

If an older `organize` LaunchAgent (`com.user.organize`) is running, the Organizer offers to turn it off, so the two don't sort the same folders. Its files are kept.

## Safety

- Everything goes **to the Trash** by default, so you can undo it. Settings has a switch for permanent deletion, and permanent deletes always ask first.
- All deleting goes through one place, `Remover`. Its `isSafe` check refuses whole folders such as `~/Library` or `~/Documents`, and anything outside your home folder except `.app` bundles in `/Applications`.
- Photos, Music and TV libraries are never scanned. macOS guards them separately, and removing files from inside them would corrupt the library.
- Apple apps and Gleam itself can't be uninstalled. Large files start unselected, and duplicates always keep one copy.
- Admin tasks use the standard macOS password dialog (`osascript … with administrator privileges`). Gleam never sees your password.

## Footprint

| | |
| --- | --- |
| Memory at idle | about 35 MB |
| CPU at idle | about 0% (one 2-second timer for the menu bar stats) |
| Scans | run on background threads and keep only their results |
| Space Lens | keeps at most 32 measured folders in memory |
| Build | `-j 2` by default to keep memory use low; `JOBS=8 scripts/build-app.sh` to go faster |

For a quick debug run without making an app bundle: `swift run`.

## Project layout

```
Sources/Gleam/
  App/        GleamApp (window, menu bar, settings), AppStore
  Core/       FileScan, Remover (the only code that deletes), Shell, SystemMonitor, Support, AI
  Scanners/   JunkScanner, LargeFileScanner, DuplicateFinder, AppScanner, LaunchItems, OrganizerEngine
  Features/   one file per tool: model + view; Watchers (Trash, disk and memory alerts)
  UI/         Theme (per-tool colours), Components, RootView/Sidebar, MenuBarView, SettingsView
scripts/      build-app.sh, make-signing-cert.sh, make-icon.swift
docs/         screenshots
```

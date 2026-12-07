import SwiftUI

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

struct Feature: Identifiable {
    var id: String { title }
    let icon: String
    let title: String
    let detail: String
}

/// Each tool gets its own colour world, like the rooms of a house.
enum Module: String, CaseIterable, Identifiable {
    case smartCare, junk, privacy, performance, uninstaller, extensions, spaceLens, largeFiles, duplicates, organizer

    var id: String { rawValue }

    var title: String {
        switch self {
        case .smartCare: "Smart Care"
        case .junk: "System Junk"
        case .privacy: "Privacy"
        case .extensions: "Extensions"
        case .performance: "Performance"
        case .uninstaller: "Uninstaller"
        case .spaceLens: "Space Lens"
        case .largeFiles: "Large & Old Files"
        case .duplicates: "Duplicates"
        case .organizer: "Organizer"
        }
    }

    var section: String? {
        switch self {
        case .smartCare: nil
        case .junk, .privacy: "Cleanup"
        case .performance: "Speed"
        case .uninstaller, .extensions: "Applications"
        case .spaceLens, .largeFiles, .duplicates, .organizer: "Files"
        }
    }

    var icon: String {
        switch self {
        case .smartCare: "sparkles"
        case .junk: "trash.fill"
        case .privacy: "hand.raised.fill"
        case .extensions: "puzzlepiece.extension.fill"
        case .performance: "gauge.with.dots.needle.67percent"
        case .uninstaller: "shippingbox.fill"
        case .spaceLens: "circle.hexagongrid.fill"
        case .largeFiles: "archivebox.fill"
        case .duplicates: "doc.on.doc.fill"
        case .organizer: "tray.2.fill"
        }
    }

    var tagline: String {
        switch self {
        case .smartCare: "One scan to clear junk, spot clutter, review apps and tune up your Mac."
        case .junk: "Clear out caches, logs, developer leftovers and the other junk your Mac collects over time."
        case .privacy: "Clear browsing history, cookies and caches, and the recent items macOS keeps."
        case .extensions: "See the Finder, Safari, Quick Look and other add-ons apps installed, and turn off the ones you don't use."
        case .performance: "See which apps are eating your memory, run maintenance and decide what starts in the background."
        case .uninstaller: "Remove apps completely — with the support files, caches and preferences they leave behind."
        case .spaceLens: "See what takes up space, folder by folder, and clear it out on the spot."
        case .largeFiles: "Find the big and forgotten files hiding in your home folder."
        case .duplicates: "Find identical copies of files and keep just one."
        case .organizer: "Keep Downloads and Desktop tidy by sorting files into folders by kind."
        }
    }

    var features: [Feature] {
        switch self {
        case .smartCare: [
            Feature(icon: "trash", title: "Cleanup", detail: "Caches, logs and other junk"),
            Feature(icon: "gauge.with.dots.needle.33percent", title: "Speed", detail: "Background items and maintenance"),
            Feature(icon: "square.grid.2x2", title: "Applications", detail: "Apps you no longer open"),
            Feature(icon: "archivebox", title: "Clutter", detail: "Large files taking up space"),
        ]
        case .junk: [
            Feature(icon: "tray.full", title: "App caches & logs", detail: "Safe to remove — apps rebuild them as needed"),
            Feature(icon: "hammer", title: "Developer junk", detail: "Xcode, npm, Homebrew, pip, Gradle and stale node_modules"),
            Feature(icon: "arrow.uturn.backward", title: "Recoverable", detail: "Everything goes to the Trash first"),
        ]
        case .privacy: [
            Feature(icon: "safari", title: "Every browser", detail: "Safari, Chrome, Arc, Brave, Edge, Vivaldi and Firefox"),
            Feature(icon: "clock.arrow.circlepath", title: "History, cookies & caches", detail: "You pick what goes; only caches start selected"),
            Feature(icon: "doc.badge.clock", title: "Recent items", detail: "The recent documents, apps and servers lists"),
        ]
        case .extensions: [
            Feature(icon: "folder.badge.gearshape", title: "Finder & Quick Look", detail: "Menu items, previews and thumbnails"),
            Feature(icon: "safari", title: "Safari & Spotlight", detail: "Browser extensions and search importers"),
            Feature(icon: "gearshape.2", title: "Plug-ins", detail: "Settings panes, screen savers and input methods"),
        ]
        case .performance: [
            Feature(icon: "memorychip", title: "Memory", detail: "Which apps use your RAM and swap, live"),
            Feature(icon: "wrench.and.screwdriver", title: "Maintenance tasks", detail: "Flush DNS, reindex Spotlight, rebuild Launch Services"),
            Feature(icon: "power", title: "Background items", detail: "Turn off agents you don't need"),
        ]
        case .uninstaller: [
            Feature(icon: "magnifyingglass", title: "Finds leftovers", detail: "Every file an app created in ~/Library"),
            Feature(icon: "arrow.counterclockwise", title: "Reset apps", detail: "Start fresh without reinstalling"),
            Feature(icon: "clock", title: "Spot unused apps", detail: "See what you haven't opened in months"),
        ]
        case .spaceLens: [
            Feature(icon: "chart.pie", title: "Visual map", detail: "Folder sizes at a glance"),
            Feature(icon: "arrow.down.right.circle", title: "Drill down", detail: "Click any folder to look inside"),
            Feature(icon: "trash", title: "Clean on the spot", detail: "Remove what you don't need"),
        ]
        case .largeFiles: [
            Feature(icon: "line.3.horizontal.decrease.circle", title: "Filter by size & age", detail: "From 50 MB up, untouched for months"),
            Feature(icon: "film", title: "Grouped by kind", detail: "Videos, archives, disk images and more"),
            Feature(icon: "eye", title: "You decide", detail: "Nothing is selected until you pick it"),
        ]
        case .duplicates: [
            Feature(icon: "number", title: "Exact matches", detail: "Compared by content, not by name"),
            Feature(icon: "checklist", title: "Smart selection", detail: "Keeps the oldest copy automatically"),
            Feature(icon: "folder.badge.plus", title: "Your folders", detail: "Downloads, Documents, Desktop or any other"),
        ]
        case .organizer: [
            Feature(icon: "list.bullet.rectangle", title: "Your rules", detail: "File types to folders, old installers to the Trash"),
            Feature(icon: "eye", title: "Preview first", detail: "See every move before it happens, and undo it"),
            Feature(icon: "bolt", title: "Automatic if you like", detail: "Sorts new files as they land"),
        ]
        }
    }

    var colors: [Color] {
        switch self {
        case .smartCare: [Color(hex: 0x1F0F47), Color(hex: 0x5A1C78), Color(hex: 0xB23A7E)]
        case .junk: [Color(hex: 0x052B2A), Color(hex: 0x0B5E4E), Color(hex: 0x1E9C76)]
        case .privacy: [Color(hex: 0x2A0A12), Color(hex: 0x6B1630), Color(hex: 0xB8324F)]
        case .extensions: [Color(hex: 0x12131F), Color(hex: 0x2E3160), Color(hex: 0x5759A8)]
        case .performance: [Color(hex: 0x2E0F08), Color(hex: 0x7A2E12), Color(hex: 0xD06E28)]
        case .uninstaller: [Color(hex: 0x08173D), Color(hex: 0x123F86), Color(hex: 0x2B7DD2)]
        case .spaceLens: [Color(hex: 0x170940), Color(hex: 0x431B86), Color(hex: 0x7C50D2)]
        case .largeFiles: [Color(hex: 0x33092A), Color(hex: 0x741652), Color(hex: 0xBB3782)]
        case .duplicates: [Color(hex: 0x062636), Color(hex: 0x0F536D), Color(hex: 0x1C90A2)]
        case .organizer: [Color(hex: 0x221905), Color(hex: 0x5E4710), Color(hex: 0xA9862A)]
        }
    }

    var accent: Color {
        switch self {
        case .smartCare: Color(hex: 0xFF63A8)
        case .junk: Color(hex: 0x5EF0B4)
        case .privacy: Color(hex: 0xFF8FA3)
        case .extensions: Color(hex: 0xA9ABFF)
        case .performance: Color(hex: 0xFFB15E)
        case .uninstaller: Color(hex: 0x6CC1FF)
        case .spaceLens: Color(hex: 0xB79BFF)
        case .largeFiles: Color(hex: 0xFF7AC1)
        case .duplicates: Color(hex: 0x6EE6F0)
        case .organizer: Color(hex: 0xFFD978)
        }
    }
}

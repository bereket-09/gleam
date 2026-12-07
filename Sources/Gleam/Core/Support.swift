import Foundation

/// The life cycle every tool screen goes through.
enum Phase: Equatable {
    case idle, scanning, results, working, done
}

/// A file or folder found by a scan, shown in a list with a checkbox.
struct FileItem: Identifiable, Hashable {
    var id: URL { url }
    let url: URL
    var name: String
    var detail: String? = nil
    var size: Int64 = 0
    var date: Date? = nil
    var kind: FileKind? = nil
    var selected: Bool = true
    /// Removed for good instead of moved to the Trash (items already in the Trash).
    var permanent: Bool = false
}

enum FileKind: String, CaseIterable, Identifiable {
    case video = "Videos"
    case archive = "Archives"
    case diskImage = "Disk Images"
    case document = "Documents"
    case audio = "Music & Audio"
    case image = "Pictures"
    case other = "Other"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .video: "film"
        case .archive: "archivebox"
        case .diskImage: "opticaldiscdrive"
        case .document: "doc.text"
        case .audio: "music.note"
        case .image: "photo"
        case .other: "doc"
        }
    }

    static func of(_ url: URL) -> FileKind {
        switch url.pathExtension.lowercased() {
        case "mp4", "mov", "m4v", "mkv", "avi", "webm", "wmv", "flv", "mpg", "mpeg": .video
        case "zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar", "zst", "lz4", "jar": .archive
        case "dmg", "iso", "img", "pkg", "sparseimage", "sparsebundle", "vmdk", "qcow2", "vdi", "ipsw", "xip": .diskImage
        case "pdf", "doc", "docx", "ppt", "pptx", "key", "pages", "numbers", "xls", "xlsx", "csv", "txt", "epub", "psd", "sketch", "fig", "ai": .document
        case "mp3", "wav", "aiff", "aif", "flac", "m4a", "aac", "ogg", "caf": .audio
        case "jpg", "jpeg", "png", "heic", "tiff", "tif", "gif", "raw", "cr2", "nef", "arw", "dng", "webp", "bmp": .image
        default: .other
        }
    }
}

/// Lets a running scan be stopped from the UI.
final class CancelToken: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return flag }
    func cancel() { lock.lock(); flag = true; lock.unlock() }
}

/// Sends progress text to the UI, at most ~15 times a second.
final class Reporter: @unchecked Sendable {
    private let lock = NSLock()
    private var last = Date.distantPast
    private let send: (String) -> Void

    init(_ send: @escaping (String) -> Void) { self.send = send }

    func post(_ message: String, force: Bool = false) {
        lock.lock()
        let now = Date()
        let go = force || now.timeIntervalSince(last) > 0.066
        if go { last = now }
        lock.unlock()
        if go { send(message) }
    }
}

final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T
    init(_ value: T) { stored = value }
    var value: T { lock.lock(); defer { lock.unlock() }; return stored }
    func mutate(_ change: (inout T) -> Void) { lock.lock(); change(&stored); lock.unlock() }
}

/// Runs blocking file-system work on a background queue.
func offMain<T>(_ work: @escaping () -> T) async -> T {
    await withCheckedContinuation { (continuation: CheckedContinuation<T, Never>) in
        DispatchQueue.global(qos: .userInitiated).async {
            continuation.resume(returning: work())
        }
    }
}

func shellQuote(_ s: String) -> String {
    "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

extension Int64 {
    var bytes: String { ByteCountFormatter.string(fromByteCount: self, countStyle: .file) }
}

extension UInt64 {
    var bytes: String { Int64(clamping: self).bytes }
}

extension URL {
    /// The path with the home folder written as ~.
    var tildePath: String {
        let home = FileScan.home.path
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }
}

private let relativeFormatter: RelativeDateTimeFormatter = {
    let f = RelativeDateTimeFormatter()
    f.unitsStyle = .full
    return f
}()

extension Date {
    var daysAgo: Int { max(0, Int(Date().timeIntervalSince(self) / 86_400)) }
    var relative: String { relativeFormatter.localizedString(for: self, relativeTo: Date()) }
}

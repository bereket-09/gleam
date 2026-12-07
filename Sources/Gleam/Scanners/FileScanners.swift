import Foundation
import CryptoKit

enum LargeFileScanner {
    private static let skipped: Set<String> = ["Library", "node_modules", ".git", "Pods", "DerivedData", ".Trash"]

    /// Every file in the home folder at least `minSize` big.
    static func scan(minSize: Int64, token: CancelToken, report: Reporter) -> [FileItem] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey,
                                      .contentModificationDateKey, .contentAccessDateKey]
        guard let e = FileScan.fm.enumerator(at: FileScan.home, includingPropertiesForKeys: keys,
                                             options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { _, _ in true }) else { return [] }
        let keySet = Set(keys)
        var out: [FileItem] = []
        var seen = 0
        for case let url as URL in e {
            seen += 1
            if seen % 500 == 0 {
                if token.isCancelled { break }
                report.post(url.deletingLastPathComponent().tildePath)
            }
            guard let v = try? url.resourceValues(forKeys: keySet) else { continue }
            if v.isDirectory == true {
                if skipped.contains(url.lastPathComponent) || FileScan.isAppLibrary(url) { e.skipDescendants() }
                continue
            }
            guard v.isRegularFile == true else { continue }
            let size = Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
            guard size >= minSize else { continue }
            let lastUsed = [v.contentAccessDate, v.contentModificationDate].compactMap { $0 }.max()
            out.append(FileItem(url: url, name: url.lastPathComponent, size: size, date: lastUsed, kind: FileKind.of(url), selected: false))
        }
        return out.sorted { $0.size > $1.size }
    }
}

struct DupGroup: Identifiable {
    let id = UUID()
    var files: [FileItem]
    var size: Int64 { files.first?.size ?? 0 }
    var wasted: Int64 { size * Int64(max(files.count - 1, 0)) }
    var allSelected: Bool { files.allSatisfy(\.selected) }
    var selectedCount: Int { files.filter(\.selected).count }
}

enum DuplicateFinder {
    private static let skipped: Set<String> = ["Library", "node_modules", ".git", "Pods", "DerivedData", ".Trash"]

    /// Files with identical contents, found by size, then a quick hash of both
    /// ends of the file, then a full SHA-256.
    static func scan(roots: [URL], minSize: Int64, token: CancelToken, report: Reporter) -> [DupGroup] {
        var bySize: [Int64: [URL]] = [:]
        var seenPaths = Set<String>()
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .fileSizeKey]
        let keySet = Set(keys)
        for root in roots {
            guard let e = FileScan.fm.enumerator(at: root, includingPropertiesForKeys: keys,
                                                 options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { _, _ in true }) else { continue }
            var seen = 0
            for case let url as URL in e {
                seen += 1
                if seen % 400 == 0 {
                    if token.isCancelled { return [] }
                    report.post(url.deletingLastPathComponent().tildePath)
                }
                guard let v = try? url.resourceValues(forKeys: keySet) else { continue }
                if v.isDirectory == true {
                    if skipped.contains(url.lastPathComponent) || FileScan.isAppLibrary(url) { e.skipDescendants() }
                    continue
                }
                guard v.isRegularFile == true, let s = v.fileSize, Int64(s) >= minSize else { continue }
                guard seenPaths.insert(url.standardizedFileURL.path).inserted else { continue }
                bySize[Int64(s), default: []].append(url)
            }
        }

        let buckets = bySize.filter { $0.value.count > 1 }.map { (size: $0.key, urls: $0.value) }
        report.post("Comparing \(buckets.reduce(0) { $0 + $1.urls.count }) files with matching sizes…", force: true)
        let groups = LockedBox<[DupGroup]>([])
        DispatchQueue.concurrentPerform(iterations: buckets.count) { i in
            if token.isCancelled { return }
            let bucket = buckets[i]
            report.post("Comparing " + bucket.urls[0].lastPathComponent)
            for quick in group(bucket.urls, by: { digest($0, partial: true) }) where quick.count > 1 {
                // The quick digest covers the whole file only up to 64 KB.
                let exact = bucket.size <= 65_536 ? [quick] : group(quick, by: { digest($0, partial: false) })
                for set in exact where set.count > 1 {
                    let g = makeGroup(set, size: bucket.size)
                    groups.mutate { $0.append(g) }
                }
            }
        }
        return groups.value.sorted { $0.wasted > $1.wasted }
    }

    private static func group(_ urls: [URL], by key: (URL) -> String?) -> [[URL]] {
        var d: [String: [URL]] = [:]
        for u in urls { if let k = key(u) { d[k, default: []].append(u) } }
        return Array(d.values)
    }

    private static func makeGroup(_ urls: [URL], size: Int64) -> DupGroup {
        let items = urls.map { url -> FileItem in
            let created = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate
            return FileItem(url: url, name: url.lastPathComponent, detail: url.deletingLastPathComponent().tildePath,
                            size: size, date: created, kind: FileKind.of(url), selected: true)
        }.sorted { ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }
        var g = DupGroup(files: items)
        if !g.files.isEmpty { g.files[0].selected = false } // keep the oldest copy
        return g
    }

    static func digest(_ url: URL, partial: Bool) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        if partial {
            if let head = try? handle.read(upToCount: 65_536) { hasher.update(data: head) }
            if let end = try? handle.seekToEnd(), end > 131_072 {
                try? handle.seek(toOffset: end - 65_536)
                if let tail = try? handle.read(upToCount: 65_536) { hasher.update(data: tail) }
            }
        } else {
            var reading = true
            while reading {
                autoreleasepool {
                    if let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty {
                        hasher.update(data: chunk)
                    } else {
                        reading = false
                    }
                }
            }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

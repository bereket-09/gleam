import Foundation

enum FileScan {
    static let fm = FileManager.default
    static var home: URL { fm.homeDirectoryForCurrentUser }

    private static let sizeKeys: Set<URLResourceKey> = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
    private static let ignoredNames: Set<String> = [".DS_Store", ".localized"]

    /// Space a single file takes on disk.
    static func allocatedSize(_ url: URL) -> Int64 {
        let v = try? url.resourceValues(forKeys: sizeKeys)
        return Int64(v?.totalFileAllocatedSize ?? v?.fileAllocatedSize ?? 0)
    }

    /// Space a file or folder takes on disk. Never follows symbolic links.
    static func size(of url: URL, token: CancelToken? = nil) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        if values?.isSymbolicLink == true { return 0 }
        guard values?.isDirectory == true else { return allocatedSize(url) }
        guard let e = fm.enumerator(at: url, includingPropertiesForKeys: Array(sizeKeys), options: [], errorHandler: { _, _ in true }) else { return 0 }
        var total: Int64 = 0
        var seen = 0
        for case let file as URL in e {
            seen += 1
            if seen % 4096 == 0, token?.isCancelled == true { break }
            guard let v = try? file.resourceValues(forKeys: sizeKeys), v.isRegularFile == true else { continue }
            total += Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
        }
        return total
    }

    /// Sizes of many items, measured in parallel. Same order as `urls`.
    static func sizes(of urls: [URL], token: CancelToken? = nil, report: Reporter? = nil) -> [Int64] {
        guard !urls.isEmpty else { return [] }
        var out = [Int64](repeating: 0, count: urls.count)
        out.withUnsafeMutableBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            DispatchQueue.concurrentPerform(iterations: urls.count) { i in
                if token?.isCancelled == true { return }
                report?.post(urls[i].tildePath)
                base[i] = size(of: urls[i], token: token)
            }
        }
        return out
    }

    static func children(of url: URL, includeHidden: Bool = true) -> [URL] {
        let options: FileManager.DirectoryEnumerationOptions = includeHidden ? [] : [.skipsHiddenFiles]
        let list = (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: options)) ?? []
        return list.filter { !ignoredNames.contains($0.lastPathComponent) }
    }

    static func exists(_ url: URL) -> Bool { fm.fileExists(atPath: url.path) }

    static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
    }
}

import Foundation

public enum FileScanner {
    /// Audio files in `urls` (files or directories, recursive). Skips hidden files, `._` resource forks
    /// and unsupported extensions; deduplicated and sorted by path.
    public static func audioFiles(in urls: [URL]) -> [URL] {
        var seen = Set<String>()
        var result: [URL] = []
        func consider(_ url: URL) {
            let name = url.lastPathComponent
            guard !name.hasPrefix("."),
                  AudioFile.supportedExtensions.contains(url.pathExtension.lowercased()) else { return }
            let std = url.standardizedFileURL
            if seen.insert(std.path).inserted { result.append(std) }
        }
        let fm = FileManager.default
        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                guard let en = fm.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey],
                                             options: [.skipsHiddenFiles]) else { continue }
                for case let f as URL in en {
                    if (try? f.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true { consider(f) }
                }
            } else {
                consider(url)
            }
        }
        return result.sorted { $0.path < $1.path }
    }
}

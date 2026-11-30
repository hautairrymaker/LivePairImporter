import Foundation

enum ArchivePathSafety {
    static func isSafe(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.hasPrefix("\\"), !path.contains("\0"), !path.contains("\\") else { return false }
        let components = path.split(separator: "/", omittingEmptySubsequences: true)
        guard !components.isEmpty, !components.contains("..") else { return false }
        // Reject Windows absolute drive paths, while allowing normal directory entries and Unicode.
        if let first = components.first, first.contains(":") { return false }
        return true
    }
}

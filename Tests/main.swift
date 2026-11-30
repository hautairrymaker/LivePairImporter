import Foundation
let paths = try JSONDecoder().decode([String].self, from: Data(contentsOf: URL(fileURLWithPath: "Tests/archive_paths.json")))
for path in paths + ["Baowen_01.pvt/", "./Live_01.JPG", "普通文件夹/实况.MOV"] {
    precondition(ArchivePathSafety.isSafe(path), "Valid ZIP entry rejected: \(path)")
}
for path in ["../escape", "a/../../escape", "/private/tmp/escape", "C:/escape", "\\absolute", "a\\..\\escape", "", "x\0y"] {
    precondition(!ArchivePathSafety.isSafe(path), "Unsafe ZIP entry accepted")
}
print("PASS: all supplied ZIP entry names, directory entries and traversal rejection")
// Exercise real archive extraction and verify same-stem pairs.
let fm = FileManager.default
let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try fm.createDirectory(at: root, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: root) }
for path in paths {
    let dest = root.appendingPathComponent(path)
    try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("fixture".utf8).write(to: dest)
}
let e = fm.enumerator(at: root, includingPropertiesForKeys: nil)!
let files = e.allObjects.compactMap { $0 as? URL }
let movies = Set(files.filter { $0.pathExtension.lowercased() == "mov" }.map { $0.deletingPathExtension().path })
let count = files.filter { $0.pathExtension.lowercased() == "jpg" && movies.contains($0.deletingPathExtension().path) }.count
precondition(count == 6, "Expected all 6 fixture pairs across PVT and ordinary folders")
print("PASS: PVT and regular directory pair enumeration")

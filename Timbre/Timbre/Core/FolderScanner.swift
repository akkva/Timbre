import Foundation

struct ScannedFile: Hashable, Sendable {
  var relativePath: String
  var fileSize: Int64
  var modified: Date
}

enum FolderScanner {
  static let audioExtensions: Set<String> = [
    "mp3", "m4a", "mp4", "aac", "flac", "wav", "aif", "aiff", "caf", "alac",
  ]

  private static func isAudio(_ name: String) -> Bool {
    audioExtensions.contains((name as NSString).pathExtension.lowercased())
  }

  static func scan(root: URL) -> [ScannedFile]? {
    guard (try? FileManager.default.contentsOfDirectory(atPath: root.path)) != nil,
      let enumerator = FileManager.default.enumerator(atPath: root.path)
    else { return nil }
    var result: [ScannedFile] = []
    while let path = enumerator.nextObject() as? String {
      let name = (path as NSString).lastPathComponent
      let attributes = enumerator.fileAttributes
      let isDirectory = attributes?[.type] as? FileAttributeType == .typeDirectory
      let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
      let modified = attributes?[.modificationDate] as? Date ?? .distantPast
      if name.hasPrefix(".") {
        if isDirectory {
          enumerator.skipDescendants()
        }
        continue
      }
      guard !isDirectory, isAudio(name) else { continue }
      result.append(
        ScannedFile(
          relativePath: path.precomposedStringWithCanonicalMapping,
          fileSize: size, modified: modified))
    }
    return result.sorted {
      $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending
    }
  }

  static func url(root: URL, relativePath: String) -> URL {
    root.appendingPathComponent(relativePath, isDirectory: false)
  }
}

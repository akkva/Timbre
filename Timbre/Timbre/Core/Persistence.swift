import Foundation

enum Persistence {
  private static let legacyItemNames = [
    "history.json",
    "library.json",
    "queues.json",
    "settings.json",
    "Artwork",
    "Lyrics",
  ]

  static var supportDirectory: URL {
    let fm = FileManager.default
    let baseURL = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .resolvingSymlinksInPath()
    let appURL = baseURL.appendingPathComponent("Timbre", isDirectory: true)

    try? fm.createDirectory(at: appURL, withIntermediateDirectories: true)
    migrateLegacyItemsIfNeeded(from: baseURL, to: appURL, fileManager: fm)

    return appURL
  }

  private static func migrateLegacyItemsIfNeeded(
    from baseURL: URL,
    to appURL: URL,
    fileManager fm: FileManager
  ) {
    for name in legacyItemNames {
      let sourceURL = baseURL.appendingPathComponent(name)
      let destinationURL = appURL.appendingPathComponent(name)

      guard fm.fileExists(atPath: sourceURL.path) else { continue }

      if fm.fileExists(atPath: destinationURL.path) {
        if sourceURL.pathExtension == "json" {
          try? fm.removeItem(at: destinationURL)
          try? fm.moveItem(at: sourceURL, to: destinationURL)
        } else {
          try? fm.removeItem(at: sourceURL)
        }
      } else {
        try? fm.moveItem(at: sourceURL, to: destinationURL)
      }
    }
  }

  static func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
    guard let data = try? Data(contentsOf: url) else { return nil }
    do {
      return try JSONDecoder().decode(type, from: data)
    } catch {
      let backup = url.appendingPathExtension("corrupt")
      try? FileManager.default.removeItem(at: backup)
      try? FileManager.default.moveItem(at: url, to: backup)
      return nil
    }
  }

  static func save<T: Encodable>(_ value: T, to url: URL) throws {
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try JSONEncoder().encode(value).write(to: url, options: .atomic)
  }
}

import AppKit
import CryptoKit

typealias ArtworkPlatformImage = NSImage

final class ArtworkCache: @unchecked Sendable {
  static let maxDimension: CGFloat = 1000
  static var defaultDirectory: URL {
    Persistence.supportDirectory.appendingPathComponent("Artwork")
  }
  static let shared = ArtworkCache(directory: ArtworkCache.defaultDirectory)

  private let directory: URL
  private let memory = NSCache<NSString, ArtworkPlatformImage>()

  init(directory: URL) {
    self.directory = directory
    memory.countLimit = 200
  }

  private func fileURL(_ key: String) -> URL { directory.appendingPathComponent("\(key).jpg") }

  @discardableResult
  func store(_ data: Data) -> String? {
    let key = SHA256.hash(data: data).prefix(16).map { String(format: "%02x", $0) }.joined()
    let url = fileURL(key)
    if FileManager.default.fileExists(atPath: url.path) { return key }

    guard let jpeg = downscaledJPEGData(from: data, maxDimension: Self.maxDimension, quality: 0.85)
    else {
      return nil
    }

    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    do { try jpeg.write(to: url, options: .atomic) } catch { return nil }
    return key
  }

  func image(forKey key: String) -> ArtworkPlatformImage? {
    if let cached = memory.object(forKey: key as NSString) { return cached }
    guard let image = NSImage(contentsOfFile: fileURL(key).path) else { return nil }
    memory.setObject(image, forKey: key as NSString)
    return image
  }

  func data(forKey key: String) -> Data? {
    let url = fileURL(key)
    guard FileManager.default.fileExists(atPath: url.path),
      let data = try? Data(contentsOf: url),
      !data.isEmpty
    else {
      return nil
    }
    return data
  }

  func prune(keeping keys: Set<String>) {
    let files =
      (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil))
      ?? []
    for file in files where !keys.contains(file.deletingPathExtension().lastPathComponent) {
      memory.removeObject(forKey: file.deletingPathExtension().lastPathComponent as NSString)
      try? FileManager.default.removeItem(at: file)
    }
  }

  private func downscaledJPEGData(from data: Data, maxDimension: CGFloat, quality: CGFloat) -> Data?
  {
    guard NSImage(data: data) != nil,
      let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: 1,
        pixelsHigh: 1,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
      )
    else {
      return renderMacJPEGData(from: data, maxDimension: maxDimension, quality: quality)
    }
    _ = rep
    return renderMacJPEGData(from: data, maxDimension: maxDimension, quality: quality)
  }

  private func renderMacJPEGData(from data: Data, maxDimension: CGFloat, quality: CGFloat) -> Data?
  {
    guard let image = NSImage(data: data) else { return nil }
    let pixelSize = pixelDimension(for: image)
    guard pixelSize.width > 0, pixelSize.height > 0 else { return nil }

    let longest = max(pixelSize.width, pixelSize.height)
    let targetSize: NSSize
    if longest > maxDimension {
      let ratio = maxDimension / longest
      targetSize = NSSize(
        width: max(1, (pixelSize.width * ratio).rounded()),
        height: max(1, (pixelSize.height * ratio).rounded())
      )
    } else {
      targetSize = NSSize(width: pixelSize.width, height: pixelSize.height)
    }

    let width = Int(targetSize.width)
    let height = Int(targetSize.height)
    guard
      let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: width,
        pixelsHigh: height,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
      )
    else {
      return nil
    }

    bitmap.size = targetSize
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    image.draw(
      in: NSRect(origin: .zero, size: targetSize),
      from: NSRect(origin: .zero, size: image.size),
      operation: .copy,
      fraction: 1.0
    )

    return bitmap.representation(using: .jpeg, properties: [.compressionFactor: quality])
  }

  private func pixelDimension(for image: NSImage) -> CGSize {
    if let rep = image.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 {
      return CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
    }
    return image.size
  }
}

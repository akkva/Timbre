import AVFoundation

struct TrackMetadata: Sendable {
  var title: String?
  var artist: String?
  var album: String?
  var albumArtist: String?
  var genre: String?
  var year: Int?
  var trackNumber: Int?
  var discNumber: Int?
  var copyright: String?
  var recordLabel: String?
  var duration: TimeInterval
  var artwork: Data?
  var lyrics: String?
}

protocol MetadataReading: Sendable {
  func read(_ url: URL) async -> TrackMetadata
  func readLyrics(_ url: URL) async -> String?
}

extension MetadataReading {
  func readLyrics(_ url: URL) async -> String? {
    await read(url).lyrics
  }
}

struct MetadataReader: MetadataReading {
  func readLyrics(_ url: URL) async -> String? {
    if AudioHeaderParser.detectFormat(url: url) == .flac,
      let flac = FLACTags.read(url),
      let text = (flac.comments["LYRICS"] ?? flac.comments["UNSYNCEDLYRICS"])?
        .trimmingCharacters(in: .whitespacesAndNewlines),
      !text.isEmpty
    {
      return text
    }

    let asset = AVURLAsset(url: url)
    if let lyrics = Self.clean(try? await asset.load(.lyrics)) {
      return lyrics
    }

    for item in (try? await asset.load(.metadata)) ?? [] {
      let idRaw = item.identifier?.rawValue.uppercased() ?? ""
      let keyStr = ((item.key as? String) ?? idRaw.components(separatedBy: "/").last ?? "")
        .uppercased()
      if item.identifier == .id3MetadataUnsynchronizedLyric
        || item.identifier == .iTunesMetadataLyrics
        || keyStr == "LYRICS"
        || keyStr == "UNSYNCEDLYRICS"
      {
        if let val = await Self.itemString(item) {
          return val
        }
      }
    }
    return nil
  }

  func read(_ url: URL) async -> TrackMetadata {
    let asset = AVURLAsset(url: url)
    var result = TrackMetadata(duration: 0)
    if let duration = try? await asset.load(.duration) {
      let seconds = CMTimeGetSeconds(duration)
      if seconds.isFinite, seconds > 0 { result.duration = seconds }
    }

    let common = (try? await asset.load(.commonMetadata)) ?? []
    func commonString(_ id: AVMetadataIdentifier) async -> String? {
      guard let item = AVMetadataItem.metadataItems(from: common, filteredByIdentifier: id).first
      else { return nil }
      return await Self.itemString(item)
    }
    result.title = await commonString(.commonIdentifierTitle)
    result.artist = await commonString(.commonIdentifierArtist)
    result.album = await commonString(.commonIdentifierAlbumName)
    if let item = AVMetadataItem.metadataItems(
      from: common, filteredByIdentifier: .commonIdentifierArtwork
    ).first {
      result.artwork = try? await item.load(.dataValue)
    }

    for item in (try? await asset.load(.metadata)) ?? [] {
      let idRaw = item.identifier?.rawValue.uppercased() ?? ""
      let keyStr = ((item.key as? String) ?? idRaw.components(separatedBy: "/").last ?? "")
        .uppercased()
      let lastSeg = idRaw.components(separatedBy: "/").last ?? ""
      let val = await Self.itemString(item)

      switch (item.identifier, keyStr, lastSeg) {
      case (.iTunesMetadataReleaseDate?, _, _), (_, "©DAY", _), (_, "TYER", _), (_, "TDRC", _),
        (_, "TYE", _), (_, "DATE", _), (_, "YEAR", _):
        if result.year == nil {
          result.year = Self.parseYear(val)
        }
      case (.id3MetadataTrackNumber?, _, _), (.iTunesMetadataTrackNumber?, _, _),
        (_, "TRACKNUMBER", _):
        if result.trackNumber == nil { result.trackNumber = await Self.number(item) }
      case (.id3MetadataPartOfASet?, _, _), (.iTunesMetadataDiscNumber?, _, _),
        (_, "DISCNUMBER", _):
        if result.discNumber == nil { result.discNumber = await Self.number(item) }
      case (.id3MetadataBand?, _, _), (.iTunesMetadataAlbumArtist?, _, _), (_, "ALBUMARTIST", _),
        (_, "ALBUM ARTIST", _):
        if result.albumArtist == nil { result.albumArtist = val }
      case (.id3MetadataUnsynchronizedLyric?, _, _), (.iTunesMetadataLyrics?, _, _),
        (_, "LYRICS", _), (_, "UNSYNCEDLYRICS", _):
        if result.lyrics == nil { result.lyrics = val }
      case (.id3MetadataContentType?, _, _), (.iTunesMetadataUserGenre?, _, _),
        (.quickTimeMetadataGenre?, _, _), (_, "GENRE", _), (_, "TCON", _), (_, "©GEN", _):
        if result.genre == nil {
          result.genre = Self.cleanGenre(val)
        }
      case (.id3MetadataCopyright?, _, _), (_, "©CPY", _), (_, "CPRT", _), (_, "TCOP", _),
        (_, "TCR", _), (_, "COPYRIGHT", _), (_, "CPY", _), (_, _, "COPYRIGHT"), (_, _, "CPY"),
        (_, _, "CPRT"), (_, _, "©CPY"):
        if result.copyright == nil {
          result.copyright = val
        }
      case (_, "©PRD", _), (_, "PRDL", _), (_, "TPUB", _), (_, "TPB", _), (_, "LABEL", _),
        (_, "RECORDLABEL", _), (_, "RECORD LABEL", _), (_, "ORGANIZATION", _), (_, "PUBLISHER", _),
        (_, _, "LABEL"), (_, _, "RECORDLABEL"), (_, _, "RECORD LABEL"), (_, _, "PUBLISHER"),
        (_, _, "©PRD")
      where !lastSeg.hasSuffix("ISRC") && !lastSeg.hasSuffix("UPC"):
        if result.recordLabel == nil {
          result.recordLabel = val
        }
      case (_, _, _) where lastSeg.hasSuffix(".LABEL") || keyStr.hasSuffix(".LABEL"):
        if result.recordLabel == nil {
          result.recordLabel = val
        }
      default:
        break
      }
    }
    if result.genre == nil {
      result.genre = await commonString(.commonIdentifierType).flatMap { Self.cleanGenre($0) }
    }
    if result.lyrics == nil { result.lyrics = Self.clean(try? await asset.load(.lyrics)) }
    let detectedFormat = AudioHeaderParser.detectFormat(url: url)
    if detectedFormat == .flac, let flac = FLACTags.read(url) {
      func text(_ keys: String...) -> String? {
        keys.lazy.compactMap { Self.clean(flac.comments[$0]) }.first
      }
      func number(_ key: String) -> Int? {
        guard let value = Int((flac.comments[key] ?? "").prefix { $0.isNumber }), value > 0 else {
          return nil
        }
        return value
      }
      result.title = result.title ?? text("TITLE")
      result.artist = result.artist ?? text("ARTIST")
      result.album = result.album ?? text("ALBUM")
      result.albumArtist = result.albumArtist ?? text("ALBUMARTIST", "ALBUM ARTIST")
      result.genre = result.genre ?? text("GENRE")
      result.year = result.year ?? Self.parseYear(text("DATE", "YEAR"))
      result.trackNumber = result.trackNumber ?? number("TRACKNUMBER")
      result.discNumber = result.discNumber ?? number("DISCNUMBER")
      result.copyright = result.copyright ?? text("COPYRIGHT", "CPY")
      result.recordLabel =
        result.recordLabel
        ?? text("LABEL", "RECORDLABEL", "RECORD LABEL", "ORGANIZATION", "PUBLISHER")
      result.lyrics = result.lyrics ?? text("LYRICS", "UNSYNCEDLYRICS")
      result.artwork = result.artwork ?? flac.picture
    }
    if detectedFormat != nil,
      result.title == nil
        || result.artist == nil
        || result.album == nil
        || result.albumArtist == nil
        || result.genre == nil
        || result.year == nil
        || result.trackNumber == nil
        || result.discNumber == nil
        || result.copyright == nil
        || result.recordLabel == nil
        || result.duration <= 0
        || result.artwork == nil
        || result.lyrics == nil
    {
      let parsed = await AudioHeaderParser.parse(url: url)
      result.title = result.title ?? parsed.title
      result.artist = result.artist ?? parsed.artist
      result.album = result.album ?? parsed.album
      result.albumArtist = result.albumArtist ?? parsed.albumArtist
      result.genre = result.genre ?? parsed.genre
      result.year = result.year ?? parsed.year
      result.trackNumber = result.trackNumber ?? parsed.trackNumber
      result.discNumber = result.discNumber ?? parsed.discNumber
      result.copyright = result.copyright ?? parsed.copyright
      result.recordLabel = result.recordLabel ?? parsed.recordLabel
      if result.duration <= 0, parsed.duration > 0 {
        result.duration = parsed.duration
      }
      result.artwork = result.artwork ?? parsed.artwork
      result.lyrics = result.lyrics ?? parsed.lyrics
    }
    if result.artwork == nil {
      result.artwork = Self.loadSiblingArtwork(for: url)
    }
    return result
  }

  private static func itemString(_ item: AVMetadataItem) async -> String? {
    if let str = Self.clean(try? await item.load(.stringValue)) {
      return str
    }
    if let data = try? await item.load(.dataValue), !data.isEmpty {
      let bytes = [UInt8](data)
      let trimmed = bytes.prefix { $0 != 0 }
      if let utf8 = Self.clean(String(bytes: trimmed, encoding: .utf8)) {
        return utf8
      }
      if let utf16be = Self.clean(String(bytes: trimmed, encoding: .utf16BigEndian)) {
        return utf16be
      }
      if let latin1 = Self.clean(String(bytes: trimmed, encoding: .isoLatin1)) {
        return latin1
      }
    }
    return nil
  }

  private static let siblingArtworkExtensions = ["jpg", "jpeg", "png", "webp"]

  static func loadSiblingArtwork(for audioURL: URL) -> Data? {
    let dir = audioURL.deletingLastPathComponent()
    let stem = audioURL.deletingPathExtension().lastPathComponent
    guard !stem.isEmpty else { return nil }
    let fm = FileManager.default
    for ext in siblingArtworkExtensions {
      let candidate = dir.appendingPathComponent("\(stem).\(ext)")
      if fm.fileExists(atPath: candidate.path),
        let data = try? Data(contentsOf: candidate),
        !data.isEmpty
      {
        return data
      }
    }
    guard
      let entries = try? fm.contentsOfDirectory(
        at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
    else {
      return nil
    }
    for entry in entries {
      let ext = entry.pathExtension.lowercased()
      guard siblingArtworkExtensions.contains(ext) else { continue }
      if entry.deletingPathExtension().lastPathComponent == stem,
        let data = try? Data(contentsOf: entry),
        !data.isEmpty
      {
        return data
      }
    }
    return nil
  }

  private static func parseYear(_ raw: String?) -> Int? {
    guard let raw = Self.clean(raw) else { return nil }
    let digits = raw.prefix { $0.isNumber }
    guard digits.count >= 4, let year = Int(digits.prefix(4)), (1000...9999).contains(year) else {
      return nil
    }
    return year
  }

  private static func cleanGenre(_ value: String??) -> String? {
    guard var text = clean(value) else { return nil }
    if text.hasPrefix("("), let close = text.firstIndex(of: ")") {
      let inside = text[text.index(after: text.startIndex)..<close]
      if !inside.isEmpty, inside.allSatisfy(\.isNumber) {
        let after = String(text[text.index(after: close)...]).trimmingCharacters(
          in: .whitespacesAndNewlines)
        if !after.isEmpty {
          text = after
        }
      }
    }
    return text
  }

  private static func clean(_ value: String??) -> String? {
    guard let text = (value ?? nil)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty
    else { return nil }
    return text
  }

  private static func number(_ item: AVMetadataItem) async -> Int? {
    if let text = try? await item.load(.stringValue) {
      let digits = text.trimmingCharacters(in: .whitespaces).prefix { $0.isNumber }
      if let value = Int(digits), value > 0 { return value }
    }
    if let value = try? await item.load(.numberValue), value.intValue > 0 { return value.intValue }
    if let data = try? await item.load(.dataValue), data.count >= 4 {
      let bytes = [UInt8](data)
      let value = Int(bytes[2]) << 8 | Int(bytes[3])
      if value > 0 { return value }
    }
    return nil
  }
}

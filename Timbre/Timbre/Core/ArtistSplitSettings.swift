import Foundation

struct ArtistSplitSettings: Equatable, Codable, Sendable {
  var isEnabled: Bool = true
  var separatorsText: String = "/, ／, \\,"
  var excludedArtistsText: String = "AC/DC"

  static let `default` = ArtistSplitSettings()

  var parsedSeparators: [String] {
    Self.parseItems(from: separatorsText).sorted { $0.count > $1.count }
  }

  var parsedExcludedArtists: [String] {
    Self.parseItems(from: excludedArtistsText)
  }

  private static func parseItems(from rawText: String) -> [String] {
    let escapedCommaPlaceholder = "\u{1D}"
    let protectedText = rawText.replacingOccurrences(of: "\\,", with: escapedCommaPlaceholder)

    var result: [String] = []
    var seen = Set<String>()
    for part in protectedText.components(separatedBy: CharacterSet(charactersIn: ",\n")) {
      let restored = part.replacingOccurrences(of: escapedCommaPlaceholder, with: ",")
      let trimmed = restored.trimmingCharacters(in: .whitespacesAndNewlines)
      let dedupKey = trimmed.lowercased()
      if !trimmed.isEmpty && seen.insert(dedupKey).inserted {
        result.append(trimmed)
      }
    }
    return result
  }
}

enum ArtistSplitter {
  private static let delimiter = "\u{1F}"
  private static let placeholderPrefix = "\u{1E}PROTECTED_"
  private static let placeholderSuffix = "\u{1E}"
  private static let commaVariants: [String] = [
    ",",       // ASCII comma (U+002C)
    "，",      // Fullwidth comma (U+FF0C)
    "、",      // Ideographic comma (U+3001)
    "､",       // Halfwidth ideographic comma (U+FF61)
    "‚",       // Single low-9 quotation mark (U+201A)
    "„",       // Double low-9 quotation mark (U+201E)
    "﹐",      // Small comma (U+FE50)
    "﹑",      // Small ideographic comma (U+FE51)
  ]

  static func split(_ rawArtist: String, settings: ArtistSplitSettings) -> [String] {
    let trimmed = rawArtist.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return [] }
    guard settings.isEnabled else { return [trimmed] }

    let separators = settings.parsedSeparators
    guard !separators.isEmpty else { return [trimmed] }

    var protectedMap: [String: String] = [:]
    var working = trimmed
    for (index, protectedName) in settings.parsedExcludedArtists.enumerated() {
      let token = "\(placeholderPrefix)\(index)\(placeholderSuffix)"
      let replaced = replaceCaseInsensitive(protectedName, with: token, in: working)
      if replaced != working {
        working = replaced
        protectedMap[token] = protectedName
      }
    }

    var matchedAny = false
    for sep in separators where working.contains(sep) {
      working = working.replacingOccurrences(of: sep, with: delimiter)
      matchedAny = true
    }

    var rawParts = matchedAny ? working.components(separatedBy: delimiter) : [working]
    let excludedLower = Set(settings.parsedExcludedArtists.map { $0.lowercased() })
    var expandedParts: [String] = []
    for part in rawParts {
      let restoredPeek = restorePlaceholders(in: part, protectedMap: protectedMap)
      if excludedLower.contains(restoredPeek.lowercased()) {
        expandedParts.append(part)
        continue
      }
      var segments = [part]
      for sep in commaVariants {
        segments = segments.flatMap { $0.components(separatedBy: sep) }
      }
      segments = segments.flatMap { chunk -> [String] in
        var pieces: [String] = []
        var current = ""
        for scalar in chunk.unicodeScalars {
          if scalar.value == 0x002C || scalar.value == 0xFF0C || scalar.value == 0x3001
            || scalar.value == 0xFF61 || scalar.value == 0xFE50 || scalar.value == 0xFE51
          {
            pieces.append(current)
            current = ""
          } else {
            current.unicodeScalars.append(scalar)
          }
        }
        pieces.append(current)
        return pieces
      }
      expandedParts.append(contentsOf: segments)
    }

    var result: [String] = []
    var seen = Set<String>()
    for part in expandedParts {
      let restored = restorePlaceholders(in: part, protectedMap: protectedMap)
      let name = restored.trimmingCharacters(in: .whitespacesAndNewlines)
      if !name.isEmpty && seen.insert(name).inserted {
        result.append(name)
      }
    }
    return result.isEmpty ? [trimmed] : result
  }

  private static func restorePlaceholders(
    in text: String, protectedMap: [String: String]
  ) -> String {
    var restored = text.trimmingCharacters(in: .whitespacesAndNewlines)
    for (token, originalName) in protectedMap where restored.contains(token) {
      restored = restored.replacingOccurrences(of: token, with: originalName)
    }
    return restored
  }

  private static func replaceCaseInsensitive(
    _ target: String, with replacement: String, in source: String
  ) -> String {
    guard !target.isEmpty else { return source }
    var output = source
    var searchStart = output.startIndex
    while searchStart < output.endIndex,
      let range = output.range(
        of: target,
        options: [.caseInsensitive, .diacriticInsensitive],
        range: searchStart..<output.endIndex
      )
    {
      output.replaceSubrange(range, with: replacement)
      let offset =
        output.distance(from: output.startIndex, to: range.lowerBound) + replacement.count
      searchStart = output.index(output.startIndex, offsetBy: min(offset, output.count))
    }
    return output
  }
}

import Foundation

struct TagSplitSettings: Equatable, Codable, Sendable {
  var isEnabled: Bool
  var separatorsText: String
  var excludedItemsText: String

  var parsedSeparators: [String] {
    Self.parseItems(from: separatorsText).sorted { $0.count > $1.count }
  }

  var parsedExcludedItems: [String] {
    Self.parseItems(from: excludedItemsText)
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

struct GenreSplitSettings: Equatable, Codable, Sendable {
  var isEnabled: Bool = false
  var separatorsText: String = "/, ／, \\,"
  var excludedGenresText: String = "R&B"

  static let `default` = GenreSplitSettings()

  var asTagSplitSettings: TagSplitSettings {
    TagSplitSettings(
      isEnabled: isEnabled,
      separatorsText: separatorsText,
      excludedItemsText: excludedGenresText
    )
  }
}

enum TagSplitter {
  private static let delimiter = "\u{1F}"
  private static let placeholderPrefix = "\u{1E}PROTECTED_"
  private static let placeholderSuffix = "\u{1E}"

  static func split(_ rawValue: String, settings: TagSplitSettings) -> [String] {
    let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return [] }
    guard settings.isEnabled else { return [trimmed] }

    let separators = settings.parsedSeparators
    guard !separators.isEmpty else { return [trimmed] }

    var protectedMap: [String: String] = [:]
    var working = trimmed
    for (index, protectedName) in settings.parsedExcludedItems.enumerated() {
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
    guard matchedAny else { return [trimmed] }

    var result: [String] = []
    var seen = Set<String>()
    for part in working.components(separatedBy: delimiter) {
      var restored = part.trimmingCharacters(in: .whitespacesAndNewlines)
      for (token, originalName) in protectedMap where restored.contains(token) {
        restored = restored.replacingOccurrences(of: token, with: originalName)
      }
      let name = restored.trimmingCharacters(in: .whitespacesAndNewlines)
      if !name.isEmpty && seen.insert(name).inserted {
        result.append(name)
      }
    }
    return result.isEmpty ? [trimmed] : result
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

enum GenreSplitter {
  private static let commaVariants: [String] = [
    ",",       // ASCII comma
    "，",      // Fullwidth comma (U+FF0C)
    "、",      // Ideographic comma (U+3001)
    "､",       // Halfwidth ideographic comma (U+FF61)
    "‚",       // Single low-9 quotation mark (U+201A)
    "„",       // Double low-9 quotation mark (U+201E)
    "﹐",      // Small comma (U+FE50)
    "﹑",      // Small ideographic comma (U+FE51)
  ]

  static func split(_ rawGenre: String, settings: GenreSplitSettings) -> [String] {
    let trimmed = rawGenre.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return [] }
    guard settings.isEnabled else { return [trimmed] }

    var effectiveSettings = settings.asTagSplitSettings
    var separators = effectiveSettings.parsedSeparators
    for extra in commaVariants {
      if !separators.contains(extra) {
        separators.append(extra)
      }
    }
    effectiveSettings.separatorsText = separators.joined(separator: "\n")

    let initialParts = TagSplitter.split(trimmed, settings: effectiveSettings)
    let excludedLower = Set(settings.asTagSplitSettings.parsedExcludedItems.map { $0.lowercased() })

    var expanded: [String] = []
    var seen = Set<String>()
    for part in initialParts {
      if excludedLower.contains(part.lowercased()) {
        if seen.insert(part).inserted {
          expanded.append(part)
        }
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
          if scalar.value == 0x002C || scalar.value == 0xFF0C || scalar.value == 0x3001 || scalar.value == 0xFF61 || scalar.value == 0xFE50 || scalar.value == 0xFE51 {
            pieces.append(current)
            current = ""
          } else {
            current.unicodeScalars.append(scalar)
          }
        }
        pieces.append(current)
        return pieces
      }

      for seg in segments {
        let cleaned = seg.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleaned.isEmpty && seen.insert(cleaned).inserted {
          expanded.append(cleaned)
        }
      }
    }
    return expanded.isEmpty ? [trimmed] : expanded
  }
}

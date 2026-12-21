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

import Foundation

enum LRCXParser {
    private static let lineRegex = try! NSRegularExpression(
        pattern: #"^\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\](.*)$"#
    )
    private static let metaRegex = try! NSRegularExpression(
        pattern: #"^\s*\[(length|ar|ti|by|al|offset):[^\]]*\]\s*$"#,
        options: .caseInsensitive
    )
    private static let tokenRegex = try! NSRegularExpression(
        pattern: #"<(\d+)(?:,(\d+))?>"#
    )

    static func isLRCX(_ text: String, fileExtension: String? = nil) -> Bool {
        if fileExtension?.lowercased() == "lrcx" { return true }
        return text.contains("[tt]") || text.contains("[tr:")
    }

    static func parse(_ text: String) -> Lyrics {
        var lines: [LyricLine] = []
        var offsetSeconds: TimeInterval = 0

        for rawLine in text.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }

            if let match = metaRegex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
               let keyRange = Range(match.range(at: 1), in: trimmed),
               trimmed[keyRange].lowercased() == "offset",
               let colonRange = trimmed.range(of: ":") {
                let rawVal = trimmed[colonRange.upperBound...].dropLast().trimmingCharacters(in: .whitespaces)
                if let ms = Double(rawVal) {
                    offsetSeconds = ms / 1000.0
                }
                continue
            }

            let nsRange = NSRange(trimmed.startIndex..., in: trimmed)
            guard let match = lineRegex.firstMatch(in: trimmed, range: nsRange) else {
                continue
            }

            let startTime = parseTimestamp(match: match, in: trimmed) + offsetSeconds
            guard let bodyRange = Range(match.range(at: 4), in: trimmed) else { continue }
            let body = String(trimmed[bodyRange])

            if body.hasPrefix("[tt]") {
                guard var last = lines.last else { continue }
                let payload = String(body.dropFirst(4))
                let baseStart = last.time ?? startTime
                let (syllables, endTime) = parseSyllables(payload, lineText: last.text, lineStart: baseStart)
                last.syllables = syllables
                if let endTime { last.endTime = endTime }
                lines[lines.count - 1] = last
            } else if body.hasPrefix("[tr:") {
                guard var last = lines.last else { continue }
                if let closeIdx = body.firstIndex(of: "]") {
                    let trText = String(body[body.index(after: closeIdx)...]).trimmingCharacters(in: .whitespaces)
                    if !trText.isEmpty {
                        last.translation = last.translation.map { "\($0)\n\(trText)" } ?? trText
                    }
                }
                lines[lines.count - 1] = last
            } else {
                let cleanText = body.trimmingCharacters(in: .whitespaces)
                guard !cleanText.isEmpty else { continue }
                lines.append(LyricLine(
                    id: lines.count,
                    time: max(0, startTime),
                    text: cleanText
                ))
            }
        }

        let hasTimed = lines.contains { $0.time != nil }
        return Lyrics(lines: lines, isTimed: hasTimed)
    }

    private static func parseTimestamp(match: NSTextCheckingResult, in text: String) -> TimeInterval {
        func str(_ i: Int) -> String? {
            guard let r = Range(match.range(at: i), in: text) else { return nil }
            return String(text[r])
        }
        let min = Double(str(1) ?? "") ?? 0
        let sec = Double(str(2) ?? "") ?? 0
        let frac = str(3).flatMap { Double("0." + $0) } ?? 0
        return min * 60 + sec + frac
    }

    private static func parseSyllables(
        _ payload: String,
        lineText: String,
        lineStart: TimeInterval
    ) -> ([LyricSyllable], TimeInterval?) {
        let nsRange = NSRange(payload.startIndex..., in: payload)
        let matches = tokenRegex.matches(in: payload, range: nsRange)
        guard !matches.isEmpty else { return ([], nil) }

        struct Token {
            let ms: Double
            let charIndex: Int?
        }

        let tokens: [Token] = matches.compactMap { m in
            guard let msRange = Range(m.range(at: 1), in: payload),
                  let ms = Double(payload[msRange]) else { return nil }
            let idx: Int? = Range(m.range(at: 2), in: payload).flatMap { Int(payload[$0]) }
            return Token(ms: ms, charIndex: idx)
        }

        let utf16Count = lineText.utf16.count
        var syllables: [LyricSyllable] = []
        var lastEndTime: TimeInterval?

        for i in 0..<tokens.count {
            let current = tokens[i]
            let start = max(0, lineStart + current.ms / 1000.0)
            guard let startChar = current.charIndex else {
                lastEndTime = start
                continue
            }
            let nextChar = (i + 1 < tokens.count ? tokens[i + 1].charIndex : nil) ?? utf16Count
            let clampedStart = max(0, min(startChar, utf16Count))
            let clampedEnd = max(clampedStart, min(nextChar, utf16Count))
            guard clampedEnd > clampedStart else { continue }

            let sIdx = lineText.utf16.index(lineText.utf16.startIndex, offsetBy: clampedStart)
            let eIdx = lineText.utf16.index(lineText.utf16.startIndex, offsetBy: clampedEnd)
            let piece = String(lineText[sIdx..<eIdx])
            guard !piece.isEmpty else { continue }

            let endTime: TimeInterval? = (i + 1 < tokens.count)
                ? max(start, lineStart + tokens[i + 1].ms / 1000.0)
                : nil
            syllables.append(LyricSyllable(text: piece, start: start, end: endTime))
            lastEndTime = endTime ?? start
        }

        return (syllables, lastEndTime)
    }
}

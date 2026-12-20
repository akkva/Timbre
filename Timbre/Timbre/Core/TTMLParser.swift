import Foundation

enum TTMLParser {
    static func parse(_ xml: String) -> Lyrics {
        guard let data = xml.data(using: .utf8) else {
            return Lyrics(lines: [], isTimed: false)
        }
        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = false
        guard parser.parse(), !delegate.lines.isEmpty else {
            return Lyrics(lines: [], isTimed: false)
        }

        let hasTimed = delegate.lines.contains { $0.time != nil }
        let sorted: [LyricLine]
        if hasTimed {
            sorted = delegate.lines
                .enumerated()
                .sorted {
                    let lt = $0.element.time ?? .greatestFiniteMagnitude
                    let rt = $1.element.time ?? .greatestFiniteMagnitude
                    return lt == rt ? $0.offset < $1.offset : lt < rt
                }
                .enumerated()
                .map { idx, item in
                    var line = item.element
                    line.id = idx
                    return line
                }
        } else {
            sorted = delegate.lines.enumerated().map { idx, item in
                var line = item
                line.id = idx
                return line
            }
        }
        return Lyrics(lines: sorted, isTimed: hasTimed)
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        private enum SpanKind {
            case main
            case translation
            case ignored // 如 ttm:role="x-bg" 背景人声
        }

        private struct SpanBuilder {
            let start: TimeInterval?
            let end: TimeInterval?
            let kind: SpanKind
            var text = ""
        }

        private var inParagraph = false
        private var pBegin: TimeInterval?
        private var pEnd: TimeInterval?
        private var pMainText = ""
        private var pTranslationText = ""
        private var syllables: [LyricSyllable] = []
        private var spanStack: [SpanBuilder] = []
        var lines: [LyricLine] = []

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String] = [:]
        ) {
            let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
            if local == "p" {
                inParagraph = true
                pBegin = attributeDict["begin"].flatMap(Self.parseTime)
                pEnd = attributeDict["end"].flatMap(Self.parseTime)
                pMainText = ""
                pTranslationText = ""
                syllables = []
                spanStack = []
            } else if inParagraph && local == "span" {
                let role = attributeDict["ttm:role"] ?? attributeDict["role"] ?? ""
                let parentKind = spanStack.last?.kind
                let kind: SpanKind
                if parentKind == .translation || role.contains("translation") {
                    kind = .translation
                } else if parentKind == .ignored || role.contains("x-bg") {
                    kind = .ignored
                } else {
                    kind = .main
                }
                let begin = attributeDict["begin"].flatMap(Self.parseTime)
                let end = attributeDict["end"].flatMap(Self.parseTime)
                spanStack.append(SpanBuilder(start: begin, end: end, kind: kind))
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard inParagraph else { return }
            if var top = spanStack.popLast() {
                top.text += string
                spanStack.append(top)
            } else {
                // 处理 <span> 之间的纯空白分隔符（如英文单词间的空格）
                let normalized = string.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                if normalized == " " {
                    if !pMainText.isEmpty && !pMainText.hasSuffix(" ") {
                        pMainText += " "
                    }
                    if let lastIdx = syllables.indices.last, !syllables[lastIdx].text.hasSuffix(" ") {
                        syllables[lastIdx].text += " "
                    }
                } else {
                    pMainText += string
                }
            }
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?
        ) {
            let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
            if inParagraph && local == "span", let span = spanStack.popLast() {
                let cleaned = span.text.trimmingCharacters(in: .newlines)
                switch span.kind {
                case .translation:
                    let trimmed = cleaned.trimmingCharacters(in: .whitespaces)
                    if !trimmed.isEmpty {
                        pTranslationText += (pTranslationText.isEmpty ? "" : "\n") + trimmed
                    }
                case .ignored:
                    break
                case .main:
                    pMainText += cleaned
                    if let start = span.start, !cleaned.trimmingCharacters(in: .whitespaces).isEmpty {
                        syllables.append(LyricSyllable(text: cleaned, start: start, end: span.end))
                    }
                }
            } else if local == "p" && inParagraph {
                inParagraph = false
                let mainText = pMainText.trimmingCharacters(in: .whitespacesAndNewlines)
                let translation = pTranslationText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !syllables.isEmpty {
                    syllables[syllables.count - 1].text = syllables[syllables.count - 1].text
                        .replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression)
                }
                if !mainText.isEmpty || !syllables.isEmpty {
                    let resolvedText = mainText.isEmpty ? syllables.map(\.text).joined() : mainText
                    lines.append(LyricLine(
                        id: lines.count,
                        time: pBegin,
                        text: resolvedText,
                        endTime: pEnd,
                        translation: translation.isEmpty ? nil : translation,
                        syllables: syllables
                    ))
                }
            }
        }

        private static func parseTime(_ raw: String) -> TimeInterval? {
            let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if s.hasSuffix("ms"), let ms = Double(s.dropLast(2)) { return ms / 1000.0 }
            if s.hasSuffix("s"), let sec = Double(s.dropLast(1)) { return sec }

            let parts = s.split(separator: ":")
            guard parts.count >= 2 else { return nil }
            let numbers = parts.compactMap { Double($0) }
            guard numbers.count == parts.count else { return nil }
            switch numbers.count {
            case 2: return numbers[0] * 60 + numbers[1]
            case 3: return numbers[0] * 3600 + numbers[1] * 60 + numbers[2]
            default: return nil
            }
        }
    }
}
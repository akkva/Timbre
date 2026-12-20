// Reference: MxIris-LyricsX-Project/LyricsKit (MPL-2.0) — Kugou v3 / KRC pipeline & parsing concepts.
// Adapted natively for Timbre (CloudLyricsClient / CloudHTTPTransport; no v2 fallback).
import Compression
import Foundation
import os

private let kugouLogger = Logger(subsystem: "Timbre", category: "Kugou")

/// Kugou lyrics client rewritten strictly following the v3 + KRC pipeline (no v2 fallback).
struct KugouLyricsClient: Sendable {
    struct KugouDecodedLyrics: Sendable {
        let syncedText: String
        let plainText: String?
        let translatedText: String?
        let hasWordTiming: Bool
    }

    private static let v3SearchHost = "mobilecdn.kugou.com"
    private static let v3SearchPath = "/api/v3/search/song"
    private static let candidatesURL = "http://krcs.kugou.com/search"
    private static let downloadHost = "lyrics.kugou.com"
    private static let downloadPath = "/download"

    private static let decodeKey: [UInt8] = [
        64, 71, 97, 119, 94, 50, 116, 71,
        81, 54, 49, 45, 206, 210, 110, 105
    ]
    private static let flagKey: [UInt8] = [0x6B, 0x72, 0x63, 0x31] // "krc1"

    private let transport: any CloudHTTPTransport
    private let userAgent: String

    init(
        transport: any CloudHTTPTransport = URLSessionCloudTransport(),
        appVersion: String = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.2.3"
    ) {
        self.transport = transport
        self.userAgent = "Timbre/\(appVersion) (https://github.com/akkva/Timbre)"
    }

    func search(query: CloudLyricsQuery) async throws -> [CloudLyricsCandidate] {
        let title = query.trimmedTitle
        let artist = query.trimmedArtist
        guard !title.isEmpty || !artist.isEmpty else {
            throw CloudLyricsError.emptyQuery
        }

        let keyword = [artist, title]
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        let songs = try await searchSongsV3(keyword: keyword)
        guard !songs.isEmpty else { return [] }

        let shortlisted = shortlist(songs: songs, targetDurationSec: query.durationSec, limit: 4)
        var candidates: [CloudLyricsCandidate] = []

        await withTaskGroup(of: [CloudLyricsCandidate].self) { group in
            for song in shortlisted {
                group.addTask {
                    await self.fetchCandidates(for: song, fallbackQuery: query)
                }
            }
            for await batch in group {
                candidates.append(contentsOf: batch)
            }
        }

        return CloudLyricsScorer.rankAndDeduplicate(candidates, for: query)
    }

    // MARK: - v3 Pipeline

    private func searchSongsV3(keyword: String) async throws -> [KugouV3SongInfo] {
        var components = URLComponents()
        components.scheme = "http"
        components.host = Self.v3SearchHost
        components.path = Self.v3SearchPath
        components.queryItems = [
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "keyword", value: keyword),
            URLQueryItem(name: "page", value: "1"),
            URLQueryItem(name: "pagesize", value: "20"),
            URLQueryItem(name: "showtype", value: "1")
        ]
        guard let url = components.url else { return [] }

        let response = try await sendGET(url: url, label: "Kugou v3 search")
        try checkStatus(response: response, label: "Kugou v3 search", url: url)

        let decoded = try JSONDecoder().decode(KugouResponseSearchResult.self, from: response.data)
        return (decoded.data?.info ?? []).filter { !$0.hash.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private func fetchCandidates(for song: KugouV3SongInfo, fallbackQuery: CloudLyricsQuery) async -> [CloudLyricsCandidate] {
        do {
            var components = URLComponents(string: Self.candidatesURL)!
            var items: [URLQueryItem] = [
                URLQueryItem(name: "ver", value: "1"),
                URLQueryItem(name: "man", value: "yes"),
                URLQueryItem(name: "client", value: "mobi"),
                URLQueryItem(name: "keyword", value: ""),
                URLQueryItem(name: "duration", value: ""),
                URLQueryItem(name: "hash", value: song.hash)
            ]
            if let albumAudioID = song.albumAudioID, albumAudioID > 0 {
                items.append(URLQueryItem(name: "album_audio_id", value: String(albumAudioID)))
            }
            components.queryItems = items
            guard let url = components.url else { return [] }

            let response = try await sendGET(url: url, label: "Kugou candidates")
            if response.statusCode == 404 { return [] }
            try checkStatus(response: response, label: "Kugou candidates", url: url)

            let candidatesResponse = try JSONDecoder().decode(KugouResponseSearchResultCandidates.self, from: response.data)
            let list = candidatesResponse.candidates ?? []
            guard !list.isEmpty else { return [] }

            let coverURL = song.transParam?.unionCover?
                .replacingOccurrences(of: "{size}", with: "480")

            var results: [CloudLyricsCandidate] = []
            for item in list.prefix(3) {
                guard let decoded = await downloadAndDecodeKRC(candidate: item) else { continue }
                let title = item.song.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? fallbackQuery.trimmedTitle
                    : item.song.trimmingCharacters(in: .whitespacesAndNewlines)
                let artist = item.singer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? fallbackQuery.trimmedArtist
                    : item.singer.trimmingCharacters(in: .whitespacesAndNewlines)
                let durSec = item.duration > 0 ? Double(item.duration) / 1000.0 : fallbackQuery.durationSec

                let candidate = CloudLyricsCandidate(
                    id: "\(CloudLyricsProviderID.kugou):\(song.hash):\(item.id)",
                    providerID: CloudLyricsProviderID.kugou,
                    sourceName: "Kugou",
                    title: title,
                    artist: artist,
                    album: song.albumID,
                    durationSec: durSec,
                    isInstrumental: false,
                    syncedLyrics: decoded.syncedText,
                    plainLyrics: decoded.plainText,
                    translatedLyrics: decoded.translatedText
                )
                if candidate.hasUsableContent {
                    _ = coverURL
                    results.append(candidate)
                }
            }
            return results
        } catch {
            kugouLogger.error("fetchCandidates error: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    private func downloadAndDecodeKRC(candidate: KugouV3CandidateItem) async -> KugouDecodedLyrics? {
        var components = URLComponents()
        components.scheme = "http"
        components.host = Self.downloadHost
        components.path = Self.downloadPath
        components.queryItems = [
            URLQueryItem(name: "id", value: candidate.id),
            URLQueryItem(name: "accesskey", value: candidate.accesskey),
            URLQueryItem(name: "fmt", value: "krc"),
            URLQueryItem(name: "charset", value: "utf8"),
            URLQueryItem(name: "client", value: "pc"),
            URLQueryItem(name: "ver", value: "1")
        ]
        guard let url = components.url else { return nil }

        do {
            let response = try await sendGET(url: url, label: "Kugou download")
            if response.statusCode == 404 { return nil }
            try checkStatus(response: response, label: "Kugou download", url: url)

            let single = try JSONDecoder().decode(KugouResponseSingleLyrics.self, from: response.data)
            guard let rawData = Data(base64Encoded: single.content, options: .ignoreUnknownCharacters),
                  let krcText = Self.decryptKugouKrc(rawData) else {
                return nil
            }

            let parsed = Self.parseKRC(krcText)
            guard !parsed.lines.isEmpty else { return nil }

            let plainLRC = parsed.lines.map { line in
                "\(CloudLyricsFormatter.formatLRCTimestamp(max(0, line.startMs / 1000.0)))\(line.plainText)"
            }.joined(separator: "\n")

            let lrcxLines = parsed.lines.compactMap { line -> String? in
                guard !line.plainText.isEmpty else { return nil }
                let ts = CloudLyricsFormatter.formatLRCTimestamp(max(0, line.startMs / 1000.0))
                if line.ttTokens.isEmpty {
                    return "\(ts)\(line.plainText)"
                }
                return "\(ts)\(line.plainText)\n\(ts)[tt]\(line.ttTokens)"
            }
            let hasWordTiming = parsed.lines.contains { !$0.ttTokens.isEmpty }
            let syncedText = hasWordTiming ? lrcxLines.joined(separator: "\n") : plainLRC

            var transLines: [String] = []
            if let transContent = parsed.languageHeader?.content.first(where: { $0.type == 1 })?.lyricContent {
                for (idx, line) in parsed.lines.enumerated() where idx < transContent.count {
                    let text = transContent[idx].joined().trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { continue }
                    let ts = CloudLyricsFormatter.formatLRCTimestamp(max(0, line.startMs / 1000.0))
                    transLines.append("\(ts)\(text)")
                }
            }

            return KugouDecodedLyrics(
                syncedText: syncedText,
                plainText: hasWordTiming ? plainLRC : nil,
                translatedText: transLines.isEmpty ? nil : transLines.joined(separator: "\n"),
                hasWordTiming: hasWordTiming
            )
        } catch {
            kugouLogger.error("download error id=\(candidate.id, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    // MARK: - KRC Decrypt & Parse

    static func decryptKugouKrc(_ data: Data) -> String? {
        guard data.starts(with: flagKey) else { return nil }

        var decrypted = data.dropFirst(4).enumerated().map { index, byte in
            byte ^ decodeKey[index & 0b1111]
        }
        guard decrypted.count > 2 else { return nil }
        decrypted.removeFirst(2)

        guard let unarchivedData = try? (Data(decrypted) as NSData).decompressed(using: .zlib) as Data else {
            return nil
        }
        return String(bytes: unarchivedData, encoding: .utf8)
    }

    private struct ParsedKRC {
        struct Line {
            let startMs: Double
            let plainText: String
            let ttTokens: String
        }

        let languageHeader: KugouKrcHeaderFieldLanguage?
        let lines: [Line]
    }

    private static func parseKRC(_ content: String) -> ParsedKRC {
        var languageHeader: KugouKrcHeaderFieldLanguage?
        let idTagRegex = try? NSRegularExpression(
            pattern: #"^(?!\[[+-]?\d+:\d+(?:\.\d+)?\])\[(.+?):(.+)\]$"#,
            options: .anchorsMatchLines
        )
        if let idTagRegex {
            let ns = content as NSString
            for match in idTagRegex.matches(in: content, range: NSRange(location: 0, length: ns.length)) {
                let key = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces)
                let value = ns.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespaces)
                if key == "language", let data = Data(base64Encoded: value, options: .ignoreUnknownCharacters) {
                    languageHeader = try? JSONDecoder().decode(KugouKrcHeaderFieldLanguage.self, from: data)
                }
            }
        }

        let lineRegex = try? NSRegularExpression(pattern: #"^\[(\d+),(\d+)\](.*)$"#, options: .anchorsMatchLines)
        let inlineRegex = try? NSRegularExpression(pattern: #"<(\d+),(\d+),0>([^<]*)"#)
        var lines: [ParsedKRC.Line] = []

        if let lineRegex {
            let ns = content as NSString
            for match in lineRegex.matches(in: content, range: NSRange(location: 0, length: ns.length)) {
                let startMs = Double(ns.substring(with: match.range(at: 1))) ?? 0
                let bodyRange = match.range(at: 3)

                var plain = ""
                var tokens: [String] = ["<0,0>"]
                var hasTags = false
                var lastMs = 0

                if let inlineRegex {
                    let matches = inlineRegex.matches(in: content, range: bodyRange)
                    for m in matches {
                        let t1 = Int(ns.substring(with: m.range(at: 1))) ?? 0
                        let t2 = Int(ns.substring(with: m.range(at: 2))) ?? 0
                        let piece = ns.substring(with: m.range(at: 3))
                        let prevCount = plain.utf16.count
                        plain += piece
                        if plain.utf16.count > prevCount {
                            let ms = max(lastMs, t1 + t2)
                            tokens.append("<\(ms),\(plain.utf16.count)>")
                            lastMs = ms
                            hasTags = true
                        }
                    }
                }

                let trimmedPlain = plain.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmedPlain.isEmpty else { continue }
                lines.append(.init(
                    startMs: startMs,
                    plainText: trimmedPlain,
                    ttTokens: hasTags ? tokens.joined() : ""
                ))
            }
        }

        return ParsedKRC(languageHeader: languageHeader, lines: lines)
    }

    // MARK: - Helpers

    private func shortlist(songs: [KugouV3SongInfo], targetDurationSec: Double?, limit: Int) -> [KugouV3SongInfo] {
        guard let targetDurationSec, targetDurationSec.isFinite, targetDurationSec > 0 else {
            return Array(songs.prefix(limit))
        }
        return Array(
            songs.sorted { abs($0.durationSec - targetDurationSec) < abs($1.durationSec - targetDurationSec) }
                .prefix(limit)
        )
    }

    private func sendGET(url: URL, label: String) async throws -> HTTPResponseData {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            return try await transport.send(request)
        } catch let err as CloudLyricsError {
            kugouLogger.error("\(label, privacy: .public) failed url=\(url.absoluteString, privacy: .public): \(err.localizedDescription, privacy: .public)")
            throw err
        } catch {
            kugouLogger.error("\(label, privacy: .public) transport error url=\(url.absoluteString, privacy: .public): \(error.localizedDescription, privacy: .public)")
            throw CloudLyricsError.network(error.localizedDescription)
        }
    }

    private func checkStatus(response: HTTPResponseData, label: String, url: URL) throws {
        if response.statusCode == 429 || response.statusCode == 503 {
            let retryAfter = response.header("Retry-After")
                .flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            throw CloudLyricsError.rateLimited(retryAfterSeconds: retryAfter)
        }
        guard (200..<300).contains(response.statusCode) else {
            kugouLogger.error("\(label, privacy: .public) HTTP \(response.statusCode) url=\(url.absoluteString, privacy: .public)")
            throw CloudLyricsError.network("\(label) HTTP \(response.statusCode)")
        }
    }
}

// MARK: - DTOs

private struct KugouResponseSearchResult: Decodable {
    struct DataBox: Decodable {
        let info: [KugouV3SongInfo]?
    }
    let data: DataBox?
}

private struct KugouV3SongInfo: Decodable {
    struct TransParam: Decodable {
        let unionCover: String?
        enum CodingKeys: String, CodingKey {
            case unionCover = "union_cover"
        }
    }

    let hash: String
    let albumID: String?
    let albumAudioID: Int?
    let duration: Double?
    let transParam: TransParam?

    enum CodingKeys: String, CodingKey {
        case hash
        case albumID = "album_id"
        case albumAudioID = "album_audio_id"
        case duration
        case transParam = "trans_param"
    }

    var durationSec: Double {
        guard let duration, duration.isFinite, duration > 0 else { return 0 }
        return duration > 10000 ? duration / 1000.0 : duration
    }
}

private struct KugouResponseSearchResultCandidates: Decodable {
    let candidates: [KugouV3CandidateItem]?
}

private struct KugouV3CandidateItem: Decodable {
    let id: String
    let accesskey: String
    let song: String
    let singer: String
    let duration: Int
}

private struct KugouResponseSingleLyrics: Decodable {
    let content: String
}

private struct KugouKrcHeaderFieldLanguage: Decodable {
    struct Content: Decodable {
        let language: Int?
        let type: Int
        let lyricContent: [[String]]
    }
    let content: [Content]
    let version: Int?
}
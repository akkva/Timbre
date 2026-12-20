// Reference: ddddxxx/LyricsKit (MPL-2.0) — QQ Music lyrics client & entity decoding concepts.
// Adapted natively for Timbre (CloudLyricsClient / CloudHTTPTransport).
import Foundation
import os

private let qqLogger = Logger(subsystem: "Timbre", category: "QQMusic")

/// Built-in no-login cloud lyrics client for QQ Music (ported from LyricsKit).
struct QQMusicLyricsClient: Sendable {
    private static let searchURL = "https://c.y.qq.com/soso/fcgi-bin/client_search_cp"
    private static let lyricURL = "https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg"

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

        let keyword = [title, artist].filter { !$0.isEmpty }.joined(separator: " ")
        let songs = try await searchSongs(keyword: keyword)
        guard !songs.isEmpty else { return [] }

        let shortlisted = shortlist(songs: songs, targetDurationSec: query.durationSec, limit: 4)
        var candidates: [CloudLyricsCandidate] = []

        await withTaskGroup(of: CloudLyricsCandidate?.self) { group in
            for song in shortlisted {
                group.addTask {
                    await fetchCandidate(for: song, fallbackQuery: query)
                }
            }
            for await item in group {
                if let item { candidates.append(item) }
            }
        }

        return CloudLyricsScorer.rankAndDeduplicate(candidates, for: query)
    }

    private func searchSongs(keyword: String) async throws -> [QQSong] {
        var comps = URLComponents(string: Self.searchURL)!
        comps.queryItems = [
            URLQueryItem(name: "w", value: keyword),
            URLQueryItem(name: "format", value: "json")
        ]
        guard let url = comps.url else { return [] }

        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 15
        req.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        let resp = try await transport.send(req)
        try checkStatus(response: resp, label: "QQMusic search")

        let jsonData = Self.stripJSONP(resp.data)
        let decoded = try JSONDecoder().decode(QQSearchResponse.self, from: jsonData)
        return decoded.data?.song?.list ?? []
    }

    private func fetchCandidate(for song: QQSong, fallbackQuery: CloudLyricsQuery) async -> CloudLyricsCandidate? {
        var comps = URLComponents(string: Self.lyricURL)!
        comps.queryItems = [
            URLQueryItem(name: "songmid", value: song.songmid),
            URLQueryItem(name: "g_tk", value: "5381"),
            URLQueryItem(name: "format", value: "json")
        ]
        guard let url = comps.url else { return nil }

        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 15
        req.setValue("https://y.qq.com/portal/player.html", forHTTPHeaderField: "Referer")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        do {
            let resp = try await transport.send(req)
            try checkStatus(response: resp, label: "QQMusic lyric")
            let jsonData = Self.stripJSONP(resp.data)
            let decoded = try JSONDecoder().decode(QQLyricResponse.self, from: jsonData)

            let lrcText = decoded.lyric.flatMap(Self.decodeBase64OrUTF8)?.decodingQQXMLEntities()
            let transText = decoded.trans.flatMap(Self.decodeBase64OrUTF8)?.decodingQQXMLEntities()

            let artistName = song.singer?.first?.name ?? fallbackQuery.trimmedArtist
            let candidate = CloudLyricsCandidate(
                id: "\(CloudLyricsProviderID.qqmusic):\(song.songmid)",
                providerID: CloudLyricsProviderID.qqmusic,
                sourceName: "QQMusic",
                title: song.songname.isEmpty ? fallbackQuery.trimmedTitle : song.songname,
                artist: artistName,
                album: song.albumname,
                durationSec: song.interval.map(Double.init) ?? fallbackQuery.durationSec,
                isInstrumental: false,
                syncedLyrics: lrcText,
                plainLyrics: nil,
                translatedLyrics: transText
            )
            return candidate.hasUsableContent ? candidate : nil
        } catch {
            qqLogger.warning("fetchCandidate error mid=\(song.songmid, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private static func stripJSONP(_ data: Data) -> Data {
        guard let raw = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) else {
            return data
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{") {
            return Data(trimmed.utf8)
        }
        guard let firstBrace = trimmed.firstIndex(of: "{"),
              let lastBrace = trimmed.lastIndex(of: "}") else {
            return data
        }
        return Data(trimmed[firstBrace...lastBrace].utf8)
    }

    private static func decodeBase64OrUTF8(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.contains("[0"), trimmed.contains(":") {
            return trimmed
        }
        if let decoded = Data(base64Encoded: trimmed, options: .ignoreUnknownCharacters),
           let utf8 = String(data: decoded, encoding: .utf8),
           !utf8.isEmpty {
            return utf8
        }
        return trimmed
    }

    private func shortlist(songs: [QQSong], targetDurationSec: Double?, limit: Int) -> [QQSong] {
        guard let target = targetDurationSec, target.isFinite, target > 0 else {
            return Array(songs.prefix(limit))
        }
        return Array(
            songs.sorted { (lhs: QQSong, rhs: QQSong) -> Bool in
                let d0 = lhs.interval.map { Swift.abs(Double($0) - target) } ?? 999.0
                let d1 = rhs.interval.map { Swift.abs(Double($0) - target) } ?? 999.0
                return d0 < d1
            }.prefix(limit)
        )
    }

    private func checkStatus(response: HTTPResponseData, label: String) throws {
        if response.statusCode == 429 || response.statusCode == 503 {
            let retryAfter = response.header("Retry-After")
                .flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            throw CloudLyricsError.rateLimited(retryAfterSeconds: retryAfter)
        }
        guard (200..<300).contains(response.statusCode) else {
            throw CloudLyricsError.network("\(label) HTTP \(response.statusCode)")
        }
    }
}

private extension String {
    func decodingQQXMLEntities() -> String {
        self
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
    }
}

private struct QQSearchResponse: Decodable {
    let data: QQSearchData?
}

private struct QQSearchData: Decodable {
    let song: QQSongList?
}

private struct QQSongList: Decodable {
    let list: [QQSong]?
}

private struct QQSong: Decodable {
    let songmid: String
    let songname: String
    let albumname: String?
    let singer: [QQSinger]?
    let interval: Int?
}

private struct QQSinger: Decodable {
    let name: String
}

private struct QQLyricResponse: Decodable {
    let lyric: String?
    let trans: String?
}
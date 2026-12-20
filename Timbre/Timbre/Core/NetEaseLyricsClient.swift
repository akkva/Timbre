// Reference: ddddxxx/LyricsKit (MPL-2.0) — NetEase lyrics client & KLyric conversion concepts.
// Adapted natively for Timbre (CloudLyricsClient / CloudHTTPTransport).
import Foundation
import os

private let neteaseLogger = Logger(subsystem: "Timbre", category: "NetEase")

/// Built-in no-login cloud lyrics client for NetEase (ported from LyricsKit).
struct NetEaseLyricsClient: Sendable {
    private static let searchURL = "https://music.163.com/api/search/pc"
    private static let lyricURL = "https://music.163.com/api/song/lyric"

    private static let lineTagRegex = try! NSRegularExpression(
        pattern: #"^\[(\d+):(\d{2})(?:[.:](\d{1,3}))?\](.*)$"#
    )
    private static let colonMsRegex = try! NSRegularExpression(
        pattern: #"(\[\d+:\d+):(\d+\])"#
    )
    private static let kTokenRegex = try! NSRegularExpression(
        pattern: #"\((\d+),(\d+)\)([^(]*)"#
    )

    private let transport: any CloudHTTPTransport
    private let userAgent: String

    init(
        transport: any CloudHTTPTransport = URLSessionCloudTransport(),
        appVersion: String = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.2.3"
    ) {
        self.transport = transport
        self.userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15 Timbre/\(appVersion)"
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

    private func searchSongs(keyword: String) async throws -> [NetEaseSong] {
        var comps = URLComponents(string: Self.searchURL)!
        comps.queryItems = [
            URLQueryItem(name: "s", value: keyword),
            URLQueryItem(name: "offset", value: "0"),
            URLQueryItem(name: "limit", value: "10"),
            URLQueryItem(name: "type", value: "1")
        ]
        guard let url = comps.url else { return [] }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        let first = try await transport.send(req)
        try checkStatus(response: first, label: "NetEase search")

        var finalData = first.data
        if let setCookie = first.header("Set-Cookie"),
           let semiIdx = setCookie.firstIndex(of: ";") {
            let cookie = String(setCookie[..<semiIdx])
            var retryReq = req
            retryReq.setValue(cookie, forHTTPHeaderField: "Cookie")
            if let retryResp = try? await transport.send(retryReq), (200..<300).contains(retryResp.statusCode) {
                finalData = retryResp.data
            }
        }

        let decoded = try JSONDecoder().decode(NetEaseSearchResponse.self, from: finalData)
        return decoded.result?.songs ?? []
    }

    private func fetchCandidate(for song: NetEaseSong, fallbackQuery: CloudLyricsQuery) async -> CloudLyricsCandidate? {
        var comps = URLComponents(string: Self.lyricURL)!
        comps.queryItems = [
            URLQueryItem(name: "id", value: String(song.id)),
            URLQueryItem(name: "lv", value: "1"),
            URLQueryItem(name: "kv", value: "1"),
            URLQueryItem(name: "tv", value: "-1")
        ]
        guard let url = comps.url else { return nil }

        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 15
        req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        do {
            let resp = try await transport.send(req)
            try checkStatus(response: resp, label: "NetEase lyric")
            let decoded = try JSONDecoder().decode(NetEaseLyricResponse.self, from: resp.data)

            let lrcLen = decoded.lrc?.lyric?.count ?? 0
            let kLen = decoded.klyric?.lyric?.count ?? 0
            let tLen = decoded.tlyric?.lyric?.count ?? 0
            let kHead = String((decoded.klyric?.lyric ?? "").prefix(120)).replacingOccurrences(of: "\n", with: "\\n")
            neteaseLogger.info("LYRICS_DBG ne id=\(song.id) lrcLen=\(lrcLen) kLen=\(kLen) tLen=\(tLen) kHead=\(kHead, privacy: .public)")

            let fixedLRC = Self.fixTimestamps(decoded.lrc?.lyric)
            let fixedKLyric = Self.fixTimestamps(decoded.klyric?.lyric)
            let fixedTlyric = Self.fixTimestamps(decoded.tlyric?.lyric)

            if let kl = fixedKLyric {
                let converted = Self.convertKLyricToLRCX(kl)
                neteaseLogger.info("LYRICS_DBG ne id=\(song.id) kLRCXNil=\(converted == nil)")
            }

            let synced: String?
            if let kl = fixedKLyric, let lrcx = Self.convertKLyricToLRCX(kl) {
                synced = lrcx
            } else {
                synced = fixedLRC
            }

            let artistName = song.artists?.first?.name ?? fallbackQuery.trimmedArtist
            let candidate = CloudLyricsCandidate(
                id: "\(CloudLyricsProviderID.netease):\(song.id)",
                providerID: CloudLyricsProviderID.netease,
                sourceName: "NetEase",
                title: song.name.isEmpty ? fallbackQuery.trimmedTitle : song.name,
                artist: artistName,
                album: song.album?.name,
                durationSec: song.duration.map { $0 / 1000.0 } ?? fallbackQuery.durationSec,
                isInstrumental: false,
                syncedLyrics: synced,
                plainLyrics: nil,
                translatedLyrics: fixedTlyric
            )
            return candidate.hasUsableContent ? candidate : nil
        } catch {
            neteaseLogger.warning("fetchCandidate error id=\(song.id): \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private static func fixTimestamps(_ raw: String?) -> String? {
        guard let raw, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let ns = raw as NSString
        return colonMsRegex.stringByReplacingMatches(
            in: raw,
            range: NSRange(location: 0, length: ns.length),
            withTemplate: "$1.$2"
        )
    }

    private static func convertKLyricToLRCX(_ klyric: String) -> String? {
        var output: [String] = []
        for rawLine in klyric.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            let ns = trimmed as NSString
            guard let match = lineTagRegex.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)) else {
                continue
            }
            let min = Double(ns.substring(with: match.range(at: 1))) ?? 0
            let sec = Double(ns.substring(with: match.range(at: 2))) ?? 0
            let frac = match.range(at: 3).location != NSNotFound
                ? (Double("0." + ns.substring(with: match.range(at: 3))) ?? 0)
                : 0
            let lineStart = min * 60 + sec + frac
            let body = ns.substring(with: match.range(at: 4))

            let bodyNS = body as NSString
            let matches = kTokenRegex.matches(in: body, range: NSRange(location: 0, length: bodyNS.length))
            guard !matches.isEmpty else { continue }

            var plain = ""
            var ttTokens = ["<0,0>"]
            var utf16Cursor = 0
            var elapsedMs = 0

            for m in matches {
                let durMs = Int(bodyNS.substring(with: m.range(at: 1))) ?? 0
                let piece = bodyNS.substring(with: m.range(at: 3))
                elapsedMs += durMs
                plain += piece
                utf16Cursor += piece.utf16.count
                if !piece.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ttTokens.append("<\(elapsedMs),\(utf16Cursor)>")
                }
            }

            let trimmedPlain = plain.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedPlain.isEmpty else { continue }
            let stamp = CloudLyricsFormatter.formatLRCTimestamp(lineStart)
            output.append("\(stamp)\(trimmedPlain)")
            output.append("\(stamp)[tt]\(ttTokens.joined())")
        }
        return output.isEmpty ? nil : output.joined(separator: "\n")
    }

    private func shortlist(songs: [NetEaseSong], targetDurationSec: Double?, limit: Int) -> [NetEaseSong] {
        guard let target = targetDurationSec, target.isFinite, target > 0 else {
            return Array(songs.prefix(limit))
        }
        return Array(
            songs.sorted { (lhs: NetEaseSong, rhs: NetEaseSong) -> Bool in
                let d0 = lhs.duration.map { Swift.abs($0 / 1000.0 - target) } ?? 999.0
                let d1 = rhs.duration.map { Swift.abs($0 / 1000.0 - target) } ?? 999.0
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

private struct NetEaseSearchResponse: Decodable {
    let result: NetEaseSearchResult?
}

private struct NetEaseSearchResult: Decodable {
    let songs: [NetEaseSong]?
}

private struct NetEaseSong: Decodable {
    let id: Int
    let name: String
    let duration: Double?
    let artists: [NetEaseArtist]?
    let album: NetEaseAlbum?
}

private struct NetEaseArtist: Decodable {
    let name: String
}

private struct NetEaseAlbum: Decodable {
    let name: String
}

private struct NetEaseLyricResponse: Decodable {
    let lrc: NetEaseLyricItem?
    let klyric: NetEaseLyricItem?
    let tlyric: NetEaseLyricItem?
}

private struct NetEaseLyricItem: Decodable {
    let lyric: String?
}
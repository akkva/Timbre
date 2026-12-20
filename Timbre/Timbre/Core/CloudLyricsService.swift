import Foundation

struct CloudLyricsExtensionDescriptor: Equatable, Hashable, Sendable {
    let id: String
    let name: String
}

/// Coordinates on-demand cloud lyrics search across built-in LRCLIB, Kugou,
/// NetEase, QQMusic, and active JS extensions with `capabilities: ["lyrics"]`.
/// Never invoked automatically during track playback.
struct CloudLyricsService: Sendable {
    let lrclib: LrclibClient
    let kugou: KugouLyricsClient
    let netease: NetEaseLyricsClient
    let qqmusic: QQMusicLyricsClient
    let extensionSearch: (@Sendable (_ extensionID: String, _ query: CloudLyricsQuery) async throws -> [CloudLyricsCandidate])?

    init(
        transport: any CloudHTTPTransport = URLSessionCloudTransport(),
        appVersion: String = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.2.3",
        extensionSearch: (@Sendable (_ extensionID: String, _ query: CloudLyricsQuery) async throws -> [CloudLyricsCandidate])? = nil
    ) {
        self.lrclib = LrclibClient(transport: transport, appVersion: appVersion)
        self.kugou = KugouLyricsClient(transport: transport, appVersion: appVersion)
        self.netease = NetEaseLyricsClient(transport: transport, appVersion: appVersion)
        self.qqmusic = QQMusicLyricsClient(transport: transport, appVersion: appVersion)
        self.extensionSearch = extensionSearch
    }

    static func sourceOptions(
        extensions: [CloudLyricsExtensionDescriptor],
        autoLabel: String
    ) -> [CloudLyricsSourceOption] {
        var options: [CloudLyricsSourceOption] = [
            CloudLyricsSourceOption(selection: .auto, label: autoLabel),
            CloudLyricsSourceOption(selection: .lrclib, label: "LRCLIB"),
            CloudLyricsSourceOption(selection: .kugou, label: "Kugou"),
            CloudLyricsSourceOption(selection: .netease, label: "NetEase"),
            CloudLyricsSourceOption(selection: .qqmusic, label: "QQMusic")
        ]
        for ext in extensions {
            options.append(CloudLyricsSourceOption(selection: .ext(id: ext.id), label: ext.name))
        }
        return options
    }

    func search(
        query: CloudLyricsQuery,
        source: CloudLyricsSourceSelection,
        activeExtensions: [CloudLyricsExtensionDescriptor]
    ) async throws -> CloudLyricsSearchResponse {
        guard !query.isEmpty else {
            throw CloudLyricsError.emptyQuery
        }

        switch source {
        case .lrclib:
            let candidates = try await lrclib.search(query: query)
            return CloudLyricsSearchResponse(candidates: candidates, failures: [])

        case .kugou:
            let candidates = try await kugou.search(query: query)
            return CloudLyricsSearchResponse(candidates: candidates, failures: [])

        case .netease:
            let candidates = try await netease.search(query: query)
            return CloudLyricsSearchResponse(candidates: candidates, failures: [])

        case .qqmusic:
            let candidates = try await qqmusic.search(query: query)
            return CloudLyricsSearchResponse(candidates: candidates, failures: [])

        case .ext(let id):
            let extDescriptor = activeExtensions.first { $0.id == id }
            guard let extensionSearch, let extDescriptor else {
                throw CloudLyricsError.providerUnavailable(id)
            }
            let raw = try await extensionSearch(extDescriptor.id, query)
            let ranked = CloudLyricsScorer.rankAndDeduplicate(raw, for: query)
            return CloudLyricsSearchResponse(candidates: ranked, failures: [])

        case .auto:
            return try await searchAllSources(query: query, activeExtensions: activeExtensions)
        }
    }

    private func searchAllSources(
        query: CloudLyricsQuery,
        activeExtensions: [CloudLyricsExtensionDescriptor]
    ) async throws -> CloudLyricsSearchResponse {
        enum TaskOutcome: Sendable {
            case success([CloudLyricsCandidate])
            case failure(CloudLyricsSourceFailure)
        }

        let lrclibClient = self.lrclib
        let kugouClient = self.kugou
        let neteaseClient = self.netease
        let qqmusicClient = self.qqmusic
        let extSearcher = self.extensionSearch

        var totalSources = 4
        var successCount = 0
        var allCandidates: [CloudLyricsCandidate] = []
        var failures: [CloudLyricsSourceFailure] = []
        var firstError: CloudLyricsError?

        await withTaskGroup(of: TaskOutcome.self) { group in
            group.addTask {
                do {
                    return .success(try await lrclibClient.search(query: query))
                } catch {
                    return .failure(CloudLyricsSourceFailure(
                        providerID: CloudLyricsProviderID.lrclib,
                        sourceName: "LRCLIB",
                        message: error.localizedDescription
                    ))
                }
            }

            group.addTask {
                do {
                    return .success(try await kugouClient.search(query: query))
                } catch {
                    return .failure(CloudLyricsSourceFailure(
                        providerID: CloudLyricsProviderID.kugou,
                        sourceName: "Kugou",
                        message: error.localizedDescription
                    ))
                }
            }

            group.addTask {
                do {
                    return .success(try await neteaseClient.search(query: query))
                } catch {
                    return .failure(CloudLyricsSourceFailure(
                        providerID: CloudLyricsProviderID.netease,
                        sourceName: "NetEase",
                        message: error.localizedDescription
                    ))
                }
            }

            group.addTask {
                do {
                    return .success(try await qqmusicClient.search(query: query))
                } catch {
                    return .failure(CloudLyricsSourceFailure(
                        providerID: CloudLyricsProviderID.qqmusic,
                        sourceName: "QQMusic",
                        message: error.localizedDescription
                    ))
                }
            }

            if let extSearcher {
                for ext in activeExtensions {
                    totalSources += 1
                    group.addTask {
                        do {
                            return .success(try await extSearcher(ext.id, query))
                        } catch {
                            return .failure(CloudLyricsSourceFailure(
                                providerID: "ext.\(ext.id)",
                                sourceName: ext.name,
                                message: error.localizedDescription
                            ))
                        }
                    }
                }
            }

            for await outcome in group {
                switch outcome {
                case .success(let list):
                    successCount += 1
                    allCandidates.append(contentsOf: list)
                case .failure(let failure):
                    failures.append(failure)
                    if firstError == nil {
                        firstError = CloudLyricsError.network(failure.message)
                    }
                }
            }
        }

        if successCount == 0, totalSources > 0, let firstError {
            throw firstError
        }

        let enriched = Self.attachFallbackTranslations(to: allCandidates)
        let ranked = CloudLyricsScorer.rankAndDeduplicate(enriched, for: query)
        return CloudLyricsSearchResponse(candidates: ranked, failures: failures)
    }

    private static func attachFallbackTranslations(to candidates: [CloudLyricsCandidate]) -> [CloudLyricsCandidate] {
        let donors = candidates.filter { $0.hasTranslation && !$0.isSyllableSynced }
        guard !donors.isEmpty else { return candidates }

        return candidates.map { cand in
            guard cand.isSyllableSynced, !cand.hasTranslation else { return cand }
            let bestDonor = donors.min { lhs, rhs in
                durationDelta(lhs.durationSec, cand.durationSec) < durationDelta(rhs.durationSec, cand.durationSec)
            }
            guard let donor = bestDonor,
                  durationDelta(donor.durationSec, cand.durationSec) <= 4.0 else {
                return cand
            }
            var updated = cand
            updated.translatedLyrics = donor.translatedLyrics
            return updated
        }
    }

    private static func durationDelta(_ a: Double?, _ b: Double?) -> Double {
        guard let a, let b, a.isFinite, b.isFinite, a > 0, b > 0 else { return 999.0 }
        return Swift.abs(a - b)
    }
}

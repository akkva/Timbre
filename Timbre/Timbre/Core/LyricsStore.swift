import Foundation

enum LyricsSource: Equatable, Sendable { case imported, sidecar, folderMatch, embedded }

extension Notification.Name {
    static let timbreLyricsDidChange = Notification.Name("TimbreLyricsDidChange")
}

enum LyricsError: LocalizedError {
    case unreadable
    case folderNotWritable
    var errorDescription: String? {
        switch self {
        case .unreadable:
            L10n.trNonisolated("That file could not be read as lyrics text.")
        case .folderNotWritable:
            L10n.trNonisolated("The song’s folder cannot be modified.")
        }
    }
}

/// Finds lyrics for a track using local sources only:
/// imported copy -> exact sibling .ttml/.lrcx/.lrc/.txt -> non-recursive folder fuzzy match -> embedded tag.
struct LyricsStore: Sendable {
    let directory: URL

    init(directory: URL) { self.directory = directory }

    private static let supportedExtensions = ["ttml", "lrcx", "lrc", "txt"]

    private func importedURL(_ trackID: String, format: LyricsFormat) -> URL {
        let stem = Track.safeCacheStem(for: trackID)
        return directory.appendingPathComponent("\(stem).\(format.rawValue)")
    }

    private func existingImportedURL(_ trackID: String) -> URL? {
        for format in LyricsFormat.allCases {
            let url = importedURL(trackID, format: format)
            if FileManager.default.fileExists(atPath: url.path) {
                return url
            }
        }
        return nil
    }

    func lyrics(
        trackID: String,
        fileURL: URL?,
        embedded: String?,
        trackTitle: String? = nil,
        trackArtist: String? = nil
    ) -> (Lyrics, LyricsSource)? {
        if let imported = existingImportedURL(trackID), let lyrics = read(imported) {
            return (lyrics, .imported)
        }
        if let fileURL {
            let base = fileURL.deletingPathExtension()
            var exactURLs: Set<URL> = []
            for ext in Self.supportedExtensions {
                let candidate = base.appendingPathExtension(ext)
                exactURLs.insert(candidate.standardizedFileURL)
                if let lyrics = read(candidate) { return (lyrics, .sidecar) }
            }
            if let folderLyrics = findFolderMatch(
                for: fileURL,
                excluding: exactURLs,
                trackTitle: trackTitle,
                trackArtist: trackArtist
            ) {
                return (folderLyrics, .folderMatch)
            }
        }
        if let embedded {
            let lyrics = LyricsDocumentParser.parse(embedded)
            if !lyrics.lines.isEmpty { return (lyrics, .embedded) }
        }
        return nil
    }

    private func findFolderMatch(
        for audioURL: URL,
        excluding exactURLs: Set<URL>,
        trackTitle: String?,
        trackArtist: String?
    ) -> Lyrics? {
        guard audioURL.isFileURL else { return nil }
        let directoryURL = audioURL.deletingLastPathComponent()
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        let audioStem = audioURL.deletingPathExtension().lastPathComponent
        struct ScoredCandidate {
            let fileName: String
            let formatPriority: Int
            let score: Double
            let lyrics: Lyrics
        }

        var candidates: [ScoredCandidate] = []
        for child in children {
            let standardized = child.standardizedFileURL
            if exactURLs.contains(standardized) { continue }
            let ext = child.pathExtension.lowercased()
            guard Self.supportedExtensions.contains(ext) else { continue }
            if let values = try? child.resourceValues(forKeys: [.isDirectoryKey]),
               values.isDirectory == true {
                continue
            }
            let stem = child.deletingPathExtension().lastPathComponent
            let score = LyricsNameMatcher.matchScore(
                candidateStem: stem,
                audioStem: audioStem,
                trackTitle: trackTitle,
                trackArtist: trackArtist
            )
            guard score >= LyricsNameMatcher.minimumMatchScore,
                  let lyrics = read(child) else {
                continue
            }
            let priority: Int
            switch ext {
            case "ttml": priority = 3
            case "lrcx": priority = 2
            case "lrc": priority = 1
            default: priority = 0
            }
            candidates.append(ScoredCandidate(
                fileName: child.lastPathComponent,
                formatPriority: priority,
                score: score,
                lyrics: lyrics
            ))
        }

        guard let best = candidates.max(by: { lhs, rhs in
            if abs(lhs.score - rhs.score) > 0.001 {
                return lhs.score < rhs.score
            }
            if lhs.lyrics.isTimed != rhs.lyrics.isTimed {
                return !lhs.lyrics.isTimed && rhs.lyrics.isTimed
            }
            if lhs.formatPriority != rhs.formatPriority {
                return lhs.formatPriority < rhs.formatPriority
            }
            return lhs.fileName.localizedCaseInsensitiveCompare(rhs.fileName) == .orderedDescending
        }) else {
            return nil
        }
        return best.lyrics
    }

    private func read(_ url: URL) -> Lyrics? {
        guard let data = try? Data(contentsOf: url), let text = LRCParser.decode(data) else { return nil }
        let lyrics = LyricsDocumentParser.parse(text, fileExtension: url.pathExtension)
        return lyrics.lines.isEmpty ? nil : lyrics
    }

    func hasImported(trackID: String) -> Bool {
        existingImportedURL(trackID) != nil
    }

    func importedFormat(trackID: String) -> LyricsFormat? {
        guard let url = existingImportedURL(trackID) else { return nil }
        return LyricsFormat(rawValue: url.pathExtension.lowercased()) ?? .lrc
    }

    func rawImportedText(trackID: String) -> String? {
        guard let url = existingImportedURL(trackID),
              let data = try? Data(contentsOf: url) else { return nil }
        return LRCParser.decode(data)
    }

    /// Copies a user-picked lyrics file into the app, stored as UTF-8.
    func importLyrics(from url: URL, trackID: String) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        guard let text = LRCParser.decode(data) else { throw LyricsError.unreadable }
        let format = LyricsDocumentParser.detectFormat(text: text, fileExtension: url.pathExtension)
        try saveImportedLyrics(text: text, trackID: trackID, format: format)
    }

    /// Saves resolved/edited lyrics text into the app's imported store as UTF-8 `.lrc`, `.lrcx`, or `.ttml`.
    func saveImportedLyrics(text: String, trackID: String, format: LyricsFormat? = nil) throws {
        let resolvedFormat = format ?? LyricsDocumentParser.detectFormat(text: text)
        guard !LyricsDocumentParser.parse(text, fileExtension: resolvedFormat.rawValue).lines.isEmpty else {
            throw LyricsError.unreadable
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        removeImported(trackID: trackID)
        try Data(text.utf8).write(to: importedURL(trackID, format: resolvedFormat), options: .atomic)
    }

    func canExportSidecar(for audioURL: URL?) -> Bool {
        guard let audioURL, audioURL.isFileURL else { return false }
        let dir = audioURL.deletingLastPathComponent()
        return FileManager.default.isWritableFile(atPath: dir.path)
    }

    /// Exports UTF-8 `.lrc`, `.lrcx`, or `.ttml` sidecar next to a writable local audio file.
    func exportSidecarLyrics(text: String, for audioURL: URL, format: LyricsFormat? = nil) throws {
        let resolvedFormat = format ?? LyricsDocumentParser.detectFormat(text: text)
        guard !LyricsDocumentParser.parse(text, fileExtension: resolvedFormat.rawValue).lines.isEmpty else {
            throw LyricsError.unreadable
        }
        guard canExportSidecar(for: audioURL) else { throw LyricsError.folderNotWritable }
        let sidecarURL = audioURL.deletingPathExtension().appendingPathExtension(resolvedFormat.rawValue)
        try Data(text.utf8).write(to: sidecarURL, options: .atomic)
    }

    func removeImported(trackID: String) {
        for format in LyricsFormat.allCases {
            try? FileManager.default.removeItem(at: importedURL(trackID, format: format))
        }
    }
}

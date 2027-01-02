import Foundation
import Observation
import SwiftUI

enum LibraryError: LocalizedError {
  case duplicateRoot
  case notAFolder
  case cannotDeleteAppFolderRoot
  case fileNotFoundOnDisk
  var errorDescription: String? {
    switch self {
    case .duplicateRoot: L10n.trNonisolated("That location is already in your library.")
    case .notAFolder: L10n.trNonisolated("That location could not be opened as a folder.")
    case .cannotDeleteAppFolderRoot:
      L10n.trNonisolated("The built-in music folder cannot be deleted from disk.")
    case .fileNotFoundOnDisk: L10n.trNonisolated("The file or folder could not be found on disk.")
    }
  }
}

@MainActor @Observable
final class LibraryStore {
  struct Album: Identifiable, Hashable {
    var id: String
    var title: String
    var artist: String
    var year: Int?
    var trackIDs: [String]
    var artworkKey: String?
    var copyright: String? = nil
    var recordLabel: String? = nil
  }

  private struct LibraryFile: Codable {
    var roots: [LibraryRoot]
    var tracks: [Track]
    var readerVersion: Int?
    var appFolderRemoved: Bool?
    var metadataOverrides: [String: TrackMetadataOverride]?
    var folderSortOrders: [String: FolderOrderState]?
    var knownAppFolders: [String]?
  }
  private static let readerVersion = 7
  @ObservationIgnored private var rereadAll = false
  private struct PlaylistFile: Codable {
    var playlists: [Playlist]
    var favourites: Set<String>
    var favouritesSortOrder: TrackSortOrder?
    var favouritesOrder: [String]?
  }

  private(set) var roots: [LibraryRoot] = []
  private(set) var tracks: [Track] = [] { didSet { rebuildIndex() } }
  private(set) var albums: [Album] = []
  private(set) var artists: [String] = []
  private(set) var genres: [String] = []
  private(set) var artistSplitSettings: ArtistSplitSettings = .default
  private(set) var genreSplitSettings: GenreSplitSettings = .default
  private(set) var playlists: [Playlist] = []
  private(set) var favourites: Set<String> = []
  private(set) var favouritesSortOrder: TrackSortOrder = .custom
  private(set) var favouritesOrder: [String] = []
  private(set) var metadataOverrides: [String: TrackMetadataOverride] = [:]
  private(set) var folderOrders: [String: FolderOrderState] = [:]
  @ObservationIgnored private var knownAppFolders: Set<String> = []
  @ObservationIgnored private var tracksBySplitArtist: [String: [Track]] = [:]
  @ObservationIgnored private var albumsBySplitArtist: [String: [Album]] = [:]
  @ObservationIgnored private var tracksBySplitGenre: [String: [Track]] = [:]
  @ObservationIgnored private let splitSettingsKey = "library.artistSplitSettings"
  @ObservationIgnored private let genreSplitSettingsKey = "library.genreSplitSettings"
  private(set) var isScanning = false
  private(set) var scanProgress: (done: Int, total: Int) = (0, 0)
  private var rootURLs: [UUID: URL] = [:]
  private(set) var appFolderRemoved = false
  @ObservationIgnored let appFolderRemovable: Bool

  @ObservationIgnored var onBeforeDeletingTracks: ((Set<String>) -> Void)?
  @ObservationIgnored var onTracksRemoved: ((Set<String>) -> Void)?
  @ObservationIgnored var onTracksRemapped: (([String: String]) -> Void)?
  @ObservationIgnored var onTrackUpdated: ((Track) -> Void)?
  @ObservationIgnored var onFolderAdded: ((_ name: String, _ trackIDs: [String]) -> Void)?
  @ObservationIgnored private var byID: [String: Track] = [:]
  @ObservationIgnored private let directory: URL
  @ObservationIgnored private let documentsURL: URL
  @ObservationIgnored private let reader: MetadataReading
  @ObservationIgnored let artwork: ArtworkCache
  @ObservationIgnored private let scanBatchSize: Int
  @ObservationIgnored private var rescanRequested = false
  private struct EmbeddedLyricsCacheEntry {
    let fileSize: Int64
    let modified: Date
    let lyrics: String?
  }

  @ObservationIgnored private var embeddedLyricsCache: [String: EmbeddedLyricsCacheEntry] = [:]

  static var appFolderName: String {
    "Music Folder"
  }

  private static var appFolderRoot: LibraryRoot {
    LibraryRoot(id: LibraryRoot.appFolderID, name: appFolderName, kind: .appFolder, bookmark: nil)
  }

  init(
    directory: URL, documentsURL: URL, reader: MetadataReading, artwork: ArtworkCache,
    scanBatchSize: Int = 100,
    appFolderRemovable: Bool = false
  ) {
    self.appFolderRemovable = appFolderRemovable
    self.scanBatchSize = max(scanBatchSize, 1)
    self.directory = directory
    self.documentsURL = documentsURL
    self.reader = reader
    self.artwork = artwork

    loadArtistSplitSettings()
    loadGenreSplitSettings()

    let file = Persistence.load(LibraryFile.self, from: libraryURL)
    rereadAll = file != nil && file?.readerVersion != Self.readerVersion
    let savedAppRoot = file?.roots.first { $0.kind == .appFolder }
    var loadedRoots = file?.roots.filter { $0.kind != .appFolder } ?? []
    appFolderRemoved = appFolderRemovable && file?.appFolderRemoved == true
    if !appFolderRemoved {
      var appRoot = Self.appFolderRoot
      appRoot.excludedPaths = savedAppRoot?.excludedPaths
      loadedRoots.insert(appRoot, at: 0)
      rootURLs[LibraryRoot.appFolderID] = documentsURL
    }
    roots = loadedRoots
    for index in roots.indices where roots[index].kind == .picked { resolve(rootAt: index) }
    metadataOverrides = file?.metadataOverrides ?? [:]
    folderOrders = file?.folderSortOrders ?? [:]
    let loadedTracks = file?.tracks ?? []
    if let savedKnown = file?.knownAppFolders {
      knownAppFolders = Set(savedKnown)
    } else if file != nil {
      knownAppFolders = Set(
        loadedTracks.filter { $0.rootID == LibraryRoot.appFolderID }.compactMap {
          Self.topFolderName($0.relativePath)
        })
    } else {
      knownAppFolders = Self.existingSubfolderNames(in: documentsURL)
    }
    tracks = loadedTracks.map { applyOverride(to: $0) }
    rebuildIndex()

    let lists = Persistence.load(PlaylistFile.self, from: playlistsURL)
    playlists = lists?.playlists ?? []
    favourites = lists?.favourites ?? []
    favouritesSortOrder = lists?.favouritesSortOrder ?? .custom
    favouritesOrder = lists?.favouritesOrder ?? []
  }

  private var libraryURL: URL { directory.appendingPathComponent("library.json") }
  private var playlistsURL: URL { directory.appendingPathComponent("playlists.json") }

  private func loadArtistSplitSettings() {
    guard let data = UserDefaults.standard.data(forKey: splitSettingsKey),
      let decoded = try? JSONDecoder().decode(ArtistSplitSettings.self, from: data)
    else {
      var settings = ArtistSplitSettings.default
      settings.isEnabled = false
      artistSplitSettings = settings
      return
    }
    artistSplitSettings = decoded
  }

  private func saveArtistSplitSettings() {
    if let data = try? JSONEncoder().encode(artistSplitSettings) {
      UserDefaults.standard.set(data, forKey: splitSettingsKey)
    }
  }

  func setArtistSplitEnabled(_ enabled: Bool) {
    guard artistSplitSettings.isEnabled != enabled else { return }
    artistSplitSettings.isEnabled = enabled
    saveArtistSplitSettings()
    rebuildIndex()
  }

  func setArtistSplitSeparatorsText(_ text: String) {
    guard artistSplitSettings.separatorsText != text else { return }
    artistSplitSettings.separatorsText = text
    saveArtistSplitSettings()
    if artistSplitSettings.isEnabled {
      rebuildIndex()
    }
  }

  func setArtistSplitExcludedArtistsText(_ text: String) {
    guard artistSplitSettings.excludedArtistsText != text else { return }
    artistSplitSettings.excludedArtistsText = text
    saveArtistSplitSettings()
    if artistSplitSettings.isEnabled {
      rebuildIndex()
    }
  }

  func resetArtistSplitSettings() {
    artistSplitSettings = .default
    saveArtistSplitSettings()
    rebuildIndex()
  }

  private func loadGenreSplitSettings() {
    guard let data = UserDefaults.standard.data(forKey: genreSplitSettingsKey),
      let decoded = try? JSONDecoder().decode(GenreSplitSettings.self, from: data)
    else {
      var settings = GenreSplitSettings.default
      settings.isEnabled = false
      genreSplitSettings = settings
      return
    }
    genreSplitSettings = decoded
  }

  private func saveGenreSplitSettings() {
    if let data = try? JSONEncoder().encode(genreSplitSettings) {
      UserDefaults.standard.set(data, forKey: genreSplitSettingsKey)
    }
  }

  func setGenreSplitEnabled(_ enabled: Bool) {
    guard genreSplitSettings.isEnabled != enabled else { return }
    genreSplitSettings.isEnabled = enabled
    saveGenreSplitSettings()
    rebuildIndex()
  }

  func setGenreSplitSeparatorsText(_ text: String) {
    guard genreSplitSettings.separatorsText != text else { return }
    genreSplitSettings.separatorsText = text
    saveGenreSplitSettings()
    if genreSplitSettings.isEnabled {
      rebuildIndex()
    }
  }

  func setGenreSplitExcludedGenresText(_ text: String) {
    guard genreSplitSettings.excludedGenresText != text else { return }
    genreSplitSettings.excludedGenresText = text
    saveGenreSplitSettings()
    if genreSplitSettings.isEnabled {
      rebuildIndex()
    }
  }

  func resetGenreSplitSettings() {
    genreSplitSettings = .default
    saveGenreSplitSettings()
    rebuildIndex()
  }

  private func saveLibrary() {
    try? Persistence.save(
      LibraryFile(
        roots: roots,
        tracks: tracks,
        readerVersion: rereadAll ? nil : Self.readerVersion,
        appFolderRemoved: appFolderRemoved ? true : nil,
        metadataOverrides: metadataOverrides.isEmpty ? nil : metadataOverrides,
        folderSortOrders: folderOrders.isEmpty ? nil : folderOrders,
        knownAppFolders: Array(knownAppFolders).sorted()
      ),
      to: libraryURL
    )
  }

  private func savePlaylists() {
    try? Persistence.save(
      PlaylistFile(
        playlists: playlists,
        favourites: favourites,
        favouritesSortOrder: favouritesSortOrder == .custom ? nil : favouritesSortOrder,
        favouritesOrder: favouritesOrder.isEmpty ? nil : favouritesOrder
      ),
      to: playlistsURL
    )
  }

  private func pruneArtworkIfNeeded(removedNonEmpty: Bool) {
    guard removedNonEmpty else { return }
    let keys = Set(tracks.compactMap(\.artworkKey))
    artwork.prune(keeping: keys)
  }

  // MARK: Roots

  private static func isDirectory(_ url: URL) -> Bool {
    var isDir: ObjCBool = false
    return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
  }

  private static func makeBookmark(_ url: URL) -> Data? {
    if let scoped = try? url.bookmarkData(options: [.withSecurityScope]) {
      return scoped
    }
    return try? url.bookmarkData()
  }

  private static func resolveBookmark(_ data: Data, isStale: inout Bool) -> URL? {
    if let scoped = try? URL(
      resolvingBookmarkData: data, options: .withSecurityScope, bookmarkDataIsStale: &isStale)
    {
      return scoped
    }
    return try? URL(resolvingBookmarkData: data, bookmarkDataIsStale: &isStale)
  }

  private func resolve(rootAt index: Int) {
    guard let bookmark = roots[index].bookmark else { return }
    var stale = false
    guard let url = Self.resolveBookmark(bookmark, isStale: &stale) else { return }
    _ = url.startAccessingSecurityScopedResource()
    guard Self.isDirectory(url) else {
      url.stopAccessingSecurityScopedResource()
      return
    }
    if stale, let fresh = Self.makeBookmark(url) { roots[index].bookmark = fresh }
    rootURLs[roots[index].id] = url
  }

  func isAvailable(_ root: LibraryRoot) -> Bool {
    rootURLs[root.id] != nil
  }
  func isRemovable(_ root: LibraryRoot) -> Bool { root.kind != .appFolder || appFolderRemovable }
  func rootURL(_ id: UUID) -> URL? { rootURLs[id] }
  func root(_ id: UUID) -> LibraryRoot? { roots.first { $0.id == id } }

  private static func canonicalPath(_ url: URL) -> String {
    let raw = url.resolvingSymlinksInPath().standardizedFileURL.path
    if raw.count > 1 && raw.hasSuffix("/") {
      return String(raw.dropLast())
    }
    return raw
  }

  private func sameLocation(_ a: URL, _ b: URL) -> Bool {
    Self.canonicalPath(a) == Self.canonicalPath(b)
  }

  func containingLocalRoot(for url: URL) -> (root: LibraryRoot, relativePath: String)? {
    let targetPath = Self.canonicalPath(url)
    var bestMatch: (root: LibraryRoot, relativePath: String, rootLength: Int)?
    for root in roots where root.kind.isLocal {
      guard let rootURL = rootURLs[root.id] else { continue }
      let rootPath = Self.canonicalPath(rootURL)
      if targetPath == rootPath {
        return (root, "")
      }
      let prefix = rootPath == "/" ? "/" : rootPath + "/"
      if targetPath.hasPrefix(prefix) {
        let rel = LibraryRoot.normalizeFolderPath(String(targetPath.dropFirst(prefix.count)))
        if bestMatch == nil || rootPath.count > bestMatch!.rootLength {
          bestMatch = (root, rel, rootPath.count)
        }
      }
    }
    return bestMatch.map { ($0.root, $0.relativePath) }
  }

  func containsLocalURL(_ url: URL) -> Bool {
    containingLocalRoot(for: url) != nil
  }

  func addRoot(url: URL) async throws {
    try await addRoot(url: url, notifyFolderAdded: true)
  }

  private func addRoot(url: URL, notifyFolderAdded: Bool) async throws {
    let scoped = url.startAccessingSecurityScopedResource()
    func fail(_ error: LibraryError) -> LibraryError {
      if scoped { url.stopAccessingSecurityScopedResource() }
      return error
    }
    guard Self.isDirectory(url) else { throw fail(.notAFolder) }
    guard containingLocalRoot(for: url) == nil else { throw fail(.duplicateRoot) }
    guard let bookmark = Self.makeBookmark(url) else { throw fail(.notAFolder) }

    let newRootID = UUID()
    let parentPath = Self.canonicalPath(url)
    let parentPrefix = parentPath == "/" ? "/" : parentPath + "/"

    var migratedExcludedPaths: [String] = []
    var containedPickedIDs: [(id: UUID, relPath: String)] = []

    for existingRoot in roots where existingRoot.kind == .picked {
      guard let childURL = rootURLs[existingRoot.id] else { continue }
      let childPath = Self.canonicalPath(childURL)
      guard childPath.hasPrefix(parentPrefix) else { continue }
      let relPath = LibraryRoot.normalizeFolderPath(String(childPath.dropFirst(parentPrefix.count)))
      guard !relPath.isEmpty else { continue }
      containedPickedIDs.append((existingRoot.id, relPath))

      for excluded in existingRoot.normalizedExcludedPaths {
        let normEx = LibraryRoot.normalizeFolderPath(excluded)
        if !normEx.isEmpty {
          migratedExcludedPaths.append("\(relPath)/\(normEx)")
        }
      }
    }

    if !containedPickedIDs.isEmpty {
      let relByChildID = Dictionary(
        uniqueKeysWithValues: containedPickedIDs.map { ($0.id, $0.relPath) })
      var trackIDMap: [String: String] = [:]
      var updatedTracks = tracks
      for idx in updatedTracks.indices {
        guard let relPrefix = relByChildID[updatedTracks[idx].rootID] else { continue }
        let oldID = updatedTracks[idx].id
        let newRel = LibraryRoot.normalizeFolderPath(
          "\(relPrefix)/\(updatedTracks[idx].relativePath)")
        let newID = Track.makeID(rootID: newRootID, relativePath: newRel)
        updatedTracks[idx].rootID = newRootID
        updatedTracks[idx].relativePath = newRel
        updatedTracks[idx].id = newID
        trackIDMap[oldID] = newID
      }

      for (childID, relPrefix) in containedPickedIDs {
        let oldPrefix = "\(childID.uuidString)::"
        let matchingKeys = folderOrders.keys.filter { $0.hasPrefix(oldPrefix) }
        for oldKey in matchingKeys {
          if let state = folderOrders.removeValue(forKey: oldKey) {
            let sub = String(oldKey.dropFirst(oldPrefix.count))
            let combined = sub.isEmpty ? relPrefix : "\(relPrefix)/\(sub)"
            folderOrders[Self.folderKey(rootID: newRootID, path: combined)] = state
          }
        }
        rootURLs[childID]?.stopAccessingSecurityScopedResource()
        rootURLs[childID] = nil
      }
      let removedIDs = Set(containedPickedIDs.map(\.id))
      roots.removeAll { removedIDs.contains($0.id) }
      tracks = updatedTracks
      remapTrackIDs(trackIDMap)
    }

    let root = LibraryRoot(
      id: newRootID,
      name: url.lastPathComponent,
      kind: .picked,
      bookmark: bookmark,
      excludedPaths: migratedExcludedPaths.isEmpty ? nil : migratedExcludedPaths.sorted()
    )
    roots.append(root)
    rootURLs[root.id] = url
    saveLibrary()
    if notifyFolderAdded {
      onFolderAdded?(root.name, [])
    }
    await rescan()
    if notifyFolderAdded {
      onFolderAdded?(root.name, tracks(under: root.id, path: "").map(\.id))
    }
  }

  func notifyFolderQueueSync(folderURL: URL) {
    let name = folderURL.lastPathComponent
    guard !name.isEmpty else { return }
    if let matchingRoot = roots.first(where: { root in
      guard let u = rootURLs[root.id] else { return false }
      return sameLocation(u, folderURL)
    }) {
      onFolderAdded?(matchingRoot.name, tracks(under: matchingRoot.id, path: "").map(\.id))
    } else {
      onFolderAdded?(name, [])
    }
  }

  func relocateRoot(_ id: UUID, to url: URL) async throws {
    guard let index = roots.firstIndex(where: { $0.id == id && $0.kind == .picked }) else { return }
    let scoped = url.startAccessingSecurityScopedResource()
    guard Self.isDirectory(url), let bookmark = Self.makeBookmark(url) else {
      if scoped { url.stopAccessingSecurityScopedResource() }
      throw LibraryError.notAFolder
    }
    rootURLs[id]?.stopAccessingSecurityScopedResource()
    roots[index].bookmark = bookmark
    roots[index].name = url.lastPathComponent
    rootURLs[id] = url
    saveLibrary()
    await rescan()
  }

  func removeRoot(_ id: UUID) {
    guard let index = roots.firstIndex(where: { $0.id == id }) else { return }

    if roots[index].kind == .appFolder {
      guard appFolderRemovable else { return }
      appFolderRemoved = true
    } else if roots[index].kind == .picked {
      rootURLs[id]?.stopAccessingSecurityScopedResource()
    }
    rootURLs[id] = nil
    roots.remove(at: index)
    let removed = Set(tracks.filter { $0.rootID == id }.map(\.id))
    tracks.removeAll { $0.rootID == id }
    forget(removed)
    saveLibrary()
  }

  func removeSubfolder(rootID: UUID, path: String) {
    let norm = LibraryRoot.normalizeFolderPath(path)
    guard !norm.isEmpty, let index = roots.firstIndex(where: { $0.id == rootID }) else { return }

    let current = roots[index].normalizedExcludedPaths.map(LibraryRoot.normalizeFolderPath).filter {
      !$0.isEmpty
    }
    let alreadyCovered = current.contains { ex in norm == ex || norm.hasPrefix(ex + "/") }
    if !alreadyCovered {
      var next = current.filter { ex in !(ex.hasPrefix(norm + "/")) }
      next.append(norm)
      next.sort()
      roots[index].excludedPaths = next
    }

    let removed = Set(
      tracks.filter {
        $0.rootID == rootID && LibraryRoot.folder(norm, contains: $0.relativePath)
      }.map(\.id))
    if !removed.isEmpty {
      tracks.removeAll { removed.contains($0.id) }
      forget(removed)
    }
    saveLibrary()
    pruneArtworkIfNeeded(removedNonEmpty: !removed.isEmpty)
  }

  func displayLocation(for track: Track) -> String {
    if let fileURL = url(for: track) {
      return fileURL.path
    }
    if let root = self.root(track.rootID) {
      let rootName = L10n.displayRootName(root)
      if track.relativePath.isEmpty {
        return rootName
      }
      return "\(rootName)/\(track.relativePath)"
    }
    return track.relativePath
  }

  func displayLocation(forRoot rootID: UUID, path: String) -> String {
    let normPath = LibraryRoot.normalizeFolderPath(path)
    if let rootURL = rootURLs[rootID] {
      let targetURL =
        normPath.isEmpty ? rootURL : rootURL.appendingPathComponent(normPath, isDirectory: true)
      return targetURL.path
    }
    if let root = self.root(rootID) {
      let rootName = L10n.displayRootName(root)
      if normPath.isEmpty {
        return rootName
      }
      return "\(rootName)/\(normPath)"
    }
    return normPath
  }

  func removeTrackFromLibrary(_ trackID: String) {
    guard let track = byID[trackID] else { return }
    let normRel = LibraryRoot.normalizeFolderPath(track.relativePath)
    if !normRel.isEmpty, let rootIndex = roots.firstIndex(where: { $0.id == track.rootID }) {
      let current = roots[rootIndex].normalizedExcludedPaths.map(LibraryRoot.normalizeFolderPath)
        .filter { !$0.isEmpty }
      let alreadyCovered = current.contains { ex in normRel == ex || normRel.hasPrefix(ex + "/") }
      if !alreadyCovered {
        var next = current
        next.append(normRel)
        next.sort()
        roots[rootIndex].excludedPaths = next
      }
    }
    tracks.removeAll { $0.id == trackID }
    forget([trackID])
    saveLibrary()
    pruneArtworkIfNeeded(removedNonEmpty: true)
  }

  private static func trashItem(at url: URL) throws {
    try FileManager.default.trashItem(at: url, resultingItemURL: nil)
  }

  func deleteTrackFile(_ trackID: String) throws {
    guard let track = byID[trackID] else {
      throw LibraryError.fileNotFoundOnDisk
    }
    guard let fileURL = url(for: track), FileManager.default.fileExists(atPath: fileURL.path) else {
      throw LibraryError.fileNotFoundOnDisk
    }
    onBeforeDeletingTracks?([trackID])
    try Self.trashItem(at: fileURL)

    tracks.removeAll { $0.id == trackID }
    forget([trackID])
    saveLibrary()
    pruneArtworkIfNeeded(removedNonEmpty: true)
  }

  func deleteFolderFiles(rootID: UUID, path: String) throws {
    let normPath = LibraryRoot.normalizeFolderPath(path)
    guard let rootIndex = roots.firstIndex(where: { $0.id == rootID }) else {
      throw LibraryError.notAFolder
    }
    let targetRoot = roots[rootIndex]
    if targetRoot.kind == .appFolder && normPath.isEmpty {
      throw LibraryError.cannotDeleteAppFolderRoot
    }
    guard let rootURL = rootURLs[rootID] else {
      throw LibraryError.fileNotFoundOnDisk
    }
    let targetURL =
      normPath.isEmpty ? rootURL : rootURL.appendingPathComponent(normPath, isDirectory: true)
    guard FileManager.default.fileExists(atPath: targetURL.path) else {
      throw LibraryError.fileNotFoundOnDisk
    }

    let removedIDs: Set<String>
    if normPath.isEmpty {
      removedIDs = Set(tracks.filter { $0.rootID == rootID }.map(\.id))
    } else {
      removedIDs = Set(
        tracks.filter {
          $0.rootID == rootID && LibraryRoot.folder(normPath, contains: $0.relativePath)
        }.map(\.id))
    }

    onBeforeDeletingTracks?(removedIDs)
    try Self.trashItem(at: targetURL)

    if normPath.isEmpty {
      let keyPrefix = "\(rootID.uuidString)::"
      if targetRoot.kind == .picked {
        rootURLs[rootID]?.stopAccessingSecurityScopedResource()
      }
      rootURLs[rootID] = nil
      roots.remove(at: rootIndex)
      tracks.removeAll { $0.rootID == rootID }
      for key in folderOrders.keys where key.hasPrefix(keyPrefix) {
        folderOrders.removeValue(forKey: key)
      }
    } else {
      if !removedIDs.isEmpty {
        tracks.removeAll { removedIDs.contains($0.id) }
      }
      if rootID == LibraryRoot.appFolderID && !normPath.contains("/") {
        knownAppFolders.remove(normPath)
      }
      if var excluded = roots[rootIndex].excludedPaths, !excluded.isEmpty {
        excluded.removeAll { LibraryRoot.folder(normPath, contains: $0) }
        roots[rootIndex].excludedPaths = excluded.isEmpty ? nil : excluded
      }
      let prefixKey = Self.folderKey(rootID: rootID, path: normPath)
      for key in folderOrders.keys where key == prefixKey || key.hasPrefix(prefixKey + "/") {
        folderOrders.removeValue(forKey: key)
      }
    }

    forget(removedIDs)
    saveLibrary()
    pruneArtworkIfNeeded(removedNonEmpty: !removedIDs.isEmpty)
  }

  func restoreExcludedFolders(_ rootID: UUID) async {
    guard let index = roots.firstIndex(where: { $0.id == rootID }),
      !roots[index].normalizedExcludedPaths.isEmpty
    else { return }
    roots[index].excludedPaths = nil
    saveLibrary()
    await rescan()
  }

  func restoreAppFolder() async {
    guard appFolderRemoved else { return }
    appFolderRemoved = false
    roots.insert(Self.appFolderRoot, at: 0)
    rootURLs[LibraryRoot.appFolderID] = documentsURL
    saveLibrary()
    onFolderAdded?(Self.appFolderName, [])
    await rescan()
    onFolderAdded?(Self.appFolderName, tracks(under: LibraryRoot.appFolderID, path: "").map(\.id))
  }

  // MARK: Scanning

  func rescan() async {
    if isScanning {
      rescanRequested = true
      while isScanning { try? await Task.sleep(nanoseconds: 50_000_000) }
      return
    }
    isScanning = true
    repeat {
      rescanRequested = false
      await scanOnce()
    } while rescanRequested
    isScanning = false
  }

  private func sortedByTitle(_ list: [Track]) -> [Track] {
    list.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
  }

  private func scanOnce() async {
    scanProgress = (0, 0)

    for index in roots.indices where roots[index].kind == .picked {
      if let url = rootURLs[roots[index].id] {
        if !Self.isDirectory(url) {
          url.stopAccessingSecurityScopedResource()
          rootURLs[roots[index].id] = nil
        }
      } else {
        resolve(rootAt: index)
      }
    }

    var kept = tracks.filter { track in
      rootURLs[track.rootID] == nil
    }
    var pending: [(root: LibraryRoot, url: URL, file: ScannedFile, old: Track?)] = []
    var removed = Set<String>()
    let reread = rereadAll

    for root in roots {
      let existingTracks = tracks.filter { $0.rootID == root.id }
      guard let rootURL = rootURLs[root.id] else { continue }
      let scanned = await Task.detached(priority: .userInitiated) {
        await MainActor.run { FolderScanner.scan(root: rootURL) }
      }.value
      guard let files = scanned, !(files.isEmpty && !existingTracks.isEmpty && root.kind == .picked)
      else {
        kept.append(contentsOf: existingTracks)
        continue
      }
      let existing = Dictionary(
        existingTracks.map { ($0.relativePath, $0) }, uniquingKeysWith: { first, _ in first })
      var seen = Set<String>()
      for file in files {
        if root.isExcluded(file.relativePath) { continue }
        guard seen.insert(file.relativePath).inserted else { continue }
        if !reread, let old = existing[file.relativePath], old.fileSize == file.fileSize,
          abs(old.modified.timeIntervalSince(file.modified)) < 0.001
        {
          kept.append(old)
        } else {
          pending.append((root, rootURL, file, existing[file.relativePath]))
        }
      }
      removed.formUnion(existing.filter { !seen.contains($0.key) }.map(\.value.id))
    }

    scanProgress = (0, pending.count)
    let now = Date()
    for (index, item) in pending.enumerated() {
      let url = FolderScanner.url(root: item.url, relativePath: item.file.relativePath)
      let metadata = await reader.read(url)
      let artworkKey = metadata.artwork.flatMap { artwork.store($0) }
      kept.append(
        makeTrack(
          root: item.root, file: item.file, metadata: metadata, artworkKey: artworkKey,
          dateAdded: item.old?.dateAdded ?? now))
      scanProgress = (index + 1, pending.count)
      if (index + 1) % scanBatchSize == 0, index + 1 < pending.count {
        let notReached = pending[(index + 1)...].compactMap(\.old)
        publish(kept + notReached)
      }
    }

    let rootsByID = Dictionary(uniqueKeysWithValues: roots.map { ($0.id, $0) })
    let final = kept.filter { track in
      guard let activeRoot = rootsByID[track.rootID] else { return false }
      return !activeRoot.isExcluded(track.relativePath)
    }
    removed = removed.filter { id in !final.contains { $0.id == id } }
    if reread { rereadAll = false }
    if !pending.isEmpty || !removed.isEmpty || final.count != tracks.count {
      publish(final)
      forget(removed)
      pruneArtworkIfNeeded(removedNonEmpty: true)
    } else if reread {
      saveLibrary()
    }

    if let appRoot = rootsByID[LibraryRoot.appFolderID], rootURLs[LibraryRoot.appFolderID] != nil {
      let onDiskFolders = Self.existingSubfolderNames(in: documentsURL)
      let newlyDiscovered = onDiskFolders.subtracting(knownAppFolders)
        .filter { !appRoot.isExcluded($0) }
        .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
      if !newlyDiscovered.isEmpty {
        knownAppFolders.formUnion(newlyDiscovered)
        saveLibrary()
        for folderName in newlyDiscovered {
          let ids = tracks(under: LibraryRoot.appFolderID, path: folderName).map(\.id)
          onFolderAdded?(folderName, ids)
        }
      }
    }
  }

  private func remapTrackIDs(_ map: [String: String]) {
    guard !map.isEmpty else { return }
    var playlistsChanged = false
    var libraryChanged = false
    for idx in playlists.indices {
      let updated = playlists[idx].trackIDs.map { map[$0] ?? $0 }
      if updated != playlists[idx].trackIDs {
        playlists[idx].trackIDs = updated
        playlistsChanged = true
      }
    }
    var newFavs = Set<String>()
    for id in favourites {
      newFavs.insert(map[id] ?? id)
    }
    if newFavs != favourites {
      favourites = newFavs
      playlistsChanged = true
    }
    let newFavOrder = favouritesOrder.map { map[$0] ?? $0 }
    if newFavOrder != favouritesOrder {
      favouritesOrder = newFavOrder
      playlistsChanged = true
    }
    for (oldID, newID) in map where oldID != newID {
      if let ov = metadataOverrides.removeValue(forKey: oldID), metadataOverrides[newID] == nil {
        if !ov.isEmpty {
          metadataOverrides[newID] = ov
        }
        libraryChanged = true
      }
    }
    for key in folderOrders.keys {
      if let existing = folderOrders[key]?.customTrackIDs {
        let updated = existing.map { map[$0] ?? $0 }
        if updated != existing {
          folderOrders[key]?.customTrackIDs = updated
          libraryChanged = true
        }
      }
    }
    if playlistsChanged { savePlaylists() }
    if libraryChanged { saveLibrary() }
    onTracksRemapped?(map)
  }

  private func publish(_ list: [Track]) {
    let rootsByID = Dictionary(uniqueKeysWithValues: roots.map { ($0.id, $0) })
    let filtered = list.filter { track in
      guard let activeRoot = rootsByID[track.rootID] else { return false }
      return !activeRoot.isExcluded(track.relativePath)
    }.map { applyOverride(to: $0) }
    tracks = sortedByTitle(filtered)
    saveLibrary()
  }

  private func applyOverride(to track: Track) -> Track {
    guard let ov = metadataOverrides[track.id] else { return track }
    var updated = track
    if let title = ov.title { updated.title = title }
    if let artist = ov.artist {
      if updated.albumArtist == updated.artist {
        updated.albumArtist = artist
      }
      updated.artist = artist
    }
    if let album = ov.album { updated.album = album }
    if let genre = ov.genre { updated.genre = genre }
    if let artworkKey = ov.artworkKey { updated.artworkKey = artworkKey }
    return updated
  }

  private static func topFolderName(_ relativePath: String) -> String? {
    let norm = LibraryRoot.normalizeFolderPath(relativePath)
    guard let slash = norm.firstIndex(of: "/") else { return nil }
    return String(norm[..<slash])
  }

  private static func existingSubfolderNames(in rootURL: URL) -> Set<String> {
    guard
      let urls = try? FileManager.default.contentsOfDirectory(
        at: rootURL,
        includingPropertiesForKeys: [.isDirectoryKey],
        options: [.skipsHiddenFiles]
      )
    else { return [] }
    var names = Set<String>()
    for url in urls {
      if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
        names.insert(url.lastPathComponent)
      }
    }
    return names
  }

  private func makeTrack(
    root: LibraryRoot, file: ScannedFile, metadata: TrackMetadata, artworkKey: String?,
    dateAdded: Date
  ) -> Track {
    let name = (file.relativePath as NSString).lastPathComponent
    let folder = ((file.relativePath as NSString).deletingLastPathComponent as NSString)
      .lastPathComponent
    let artist = metadata.artist ?? "Unknown Artist"
    let base = Track(
      id: Track.makeID(rootID: root.id, relativePath: file.relativePath),
      rootID: root.id,
      relativePath: file.relativePath,
      title: metadata.title ?? (name as NSString).deletingPathExtension,
      artist: artist,
      album: metadata.album ?? (folder.isEmpty ? "Unknown Album" : folder),
      albumArtist: metadata.albumArtist ?? artist,
      trackNumber: metadata.trackNumber,
      discNumber: metadata.discNumber,
      duration: metadata.duration,
      fileSize: file.fileSize,
      modified: file.modified,
      hasEmbeddedLyrics: metadata.lyrics != nil,
      dateAdded: dateAdded,
      artworkKey: artworkKey,
      genre: metadata.genre,
      year: metadata.year,
      metadataOrigin: .embeddedTags,
      copyright: metadata.copyright,
      recordLabel: metadata.recordLabel)
    return applyOverride(to: base)
  }

  private func forget(_ ids: Set<String>) {
    guard !ids.isEmpty else { return }
    for index in playlists.indices { playlists[index].trackIDs.removeAll { ids.contains($0) } }
    favourites.subtract(ids)
    favouritesOrder.removeAll { ids.contains($0) }
    for id in ids { metadataOverrides.removeValue(forKey: id) }
    for key in folderOrders.keys {
      folderOrders[key]?.customTrackIDs.removeAll { ids.contains($0) }
    }
    savePlaylists()
    onTracksRemoved?(ids)
  }

  // MARK: Lookup

  private func rebuildIndex() {
    byID = Dictionary(tracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    var groups: [String: [Track]] = [:]
    var artistMap: [String: [Track]] = [:]
    var allArtistNames = Set<String>()
    var genreMap: [String: [Track]] = [:]
    var allGenreNames = Set<String>()

    for track in tracks {
      groups["\(track.albumArtist)\u{1F}\(track.album)", default: []].append(track)

      let splitNames = ArtistSplitter.split(track.artist, settings: artistSplitSettings)
      for name in splitNames {
        allArtistNames.insert(name)
        artistMap[name, default: []].append(track)
      }

      let splitGenres = GenreSplitter.split(track.displayGenre, settings: genreSplitSettings)
      for genre in splitGenres {
        allGenreNames.insert(genre)
        genreMap[genre, default: []].append(track)
      }
    }

    let builtAlbums = groups.map { key, members in
      let sorted = members.sorted {
        ($0.discNumber ?? 1, $0.trackNumber ?? Int.max, $0.title) < (
          $1.discNumber ?? 1, $1.trackNumber ?? Int.max, $1.title
        )
      }
      let albumYear = sorted.lazy.compactMap(\.year).first
      let albumCopyright = sorted.lazy.compactMap {
        $0.copyright?.trimmingCharacters(in: .whitespacesAndNewlines)
      }.first { !$0.isEmpty }
      let albumRecordLabel = sorted.lazy.compactMap {
        $0.recordLabel?.trimmingCharacters(in: .whitespacesAndNewlines)
      }.first { !$0.isEmpty }
      return Album(
        id: key,
        title: sorted[0].album,
        artist: sorted[0].albumArtist,
        year: albumYear,
        trackIDs: sorted.map(\.id),
        artworkKey: sorted.lazy.compactMap(\.artworkKey).first,
        copyright: albumCopyright,
        recordLabel: albumRecordLabel
      )
    }.sorted {
      let order = $0.title.localizedStandardCompare($1.title)
      return order == .orderedSame ? $0.artist < $1.artist : order == .orderedAscending
    }

    var albumMap: [String: [Album]] = [:]
    for album in builtAlbums {
      let splitAlbumArtists = ArtistSplitter.split(album.artist, settings: artistSplitSettings)
      for name in splitAlbumArtists {
        albumMap[name, default: []].append(album)
      }
    }

    albums = builtAlbums
    albumsBySplitArtist = albumMap
    tracksBySplitArtist = artistMap
    artists = allArtistNames.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    tracksBySplitGenre = genreMap
    genres = allGenreNames.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
  }

  func track(_ id: String) -> Track? { byID[id] }
  func tracks(_ ids: [String]) -> [Track] { ids.compactMap { byID[$0] } }

  var defaultLocalSaveDirectory: URL { documentsURL }

  func url(for track: Track) -> URL? {
    rootURLs[track.rootID].map { FolderScanner.url(root: $0, relativePath: track.relativePath) }
  }

  func isAvailable(_ track: Track) -> Bool {
    rootURLs[track.rootID] != nil
  }

  func embeddedLyrics(for track: Track) async -> String? {
    guard track.hasEmbeddedLyrics, let url = url(for: track) else { return nil }
    if let cached = embeddedLyricsCache[track.id],
      cached.fileSize == track.fileSize,
      abs(cached.modified.timeIntervalSince(track.modified)) < 0.001
    {
      return cached.lyrics
    }
    let lyrics = await reader.readLyrics(url)
    embeddedLyricsCache[track.id] = EmbeddedLyricsCacheEntry(
      fileSize: track.fileSize,
      modified: track.modified,
      lyrics: lyrics
    )
    return lyrics
  }

  func albums(byArtist artist: String) -> [Album] {
    albumsBySplitArtist[artist] ?? []
  }

  func tracks(byArtist artist: String) -> [Track] {
    tracksBySplitArtist[artist] ?? []
  }

  func tracks(byGenre genre: String) -> [Track] {
    tracksBySplitGenre[genre] ?? []
  }

  // MARK: Metadata editing & search

  @discardableResult
  func updateTrackMetadata(
    id: String,
    title: String,
    artist: String,
    albumArtist: String? = nil,
    album: String,
    genre: String,
    trackNumber: Int? = nil,
    artworkData: Data? = nil
  ) -> Track? {
    guard let index = tracks.firstIndex(where: { $0.id == id }) else { return nil }
    let existing = tracks[index]
    let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
    let cleanArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
    let cleanAlbumArtist = albumArtist?.trimmingCharacters(in: .whitespacesAndNewlines)
    let cleanAlbum = album.trimmingCharacters(in: .whitespacesAndNewlines)
    let cleanGenre = genre.trimmingCharacters(in: .whitespacesAndNewlines)

    let finalTitle = cleanTitle.isEmpty ? existing.title : cleanTitle
    let finalArtist = cleanArtist.isEmpty ? "Unknown Artist" : cleanArtist
    let finalAlbumArtist: String
    if let cleanAlbumArtist {
      finalAlbumArtist = cleanAlbumArtist.isEmpty ? finalArtist : cleanAlbumArtist
    } else {
      finalAlbumArtist =
        existing.albumArtist == existing.artist ? finalArtist : existing.albumArtist
    }
    let finalAlbum = cleanAlbum.isEmpty ? "Unknown Album" : cleanAlbum
    let newArtworkKey =
      artworkData.flatMap { artwork.store($0) } ?? metadataOverrides[id]?.artworkKey

    let override = TrackMetadataOverride(
      title: finalTitle,
      artist: finalArtist,
      album: finalAlbum,
      genre: cleanGenre,
      artworkKey: newArtworkKey
    )
    metadataOverrides[id] = override

    var updated = existing
    updated.title = finalTitle
    updated.artist = finalArtist
    updated.albumArtist = finalAlbumArtist
    updated.album = finalAlbum
    updated.genre = cleanGenre
    updated.trackNumber = trackNumber
    if let newArtworkKey {
      updated.artworkKey = newArtworkKey
    }
    updated.metadataOrigin = .userOverride
    tracks[index] = updated
    saveLibrary()
    onTrackUpdated?(updated)

    if let fileURL = url(for: updated) {
      let payload = AudioTagWriter.Payload(
        title: finalTitle,
        artist: finalArtist,
        album: finalAlbum,
        genre: cleanGenre,
        artworkData: artworkData,
        albumArtist: finalAlbumArtist
      )
      Task.detached(priority: .utility) { [weak self] in
        let wrote = await AudioTagWriter.write(payload, to: fileURL)
        if wrote,
          let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
          let mtime = attrs[.modificationDate] as? Date,
          let size = (attrs[.size] as? NSNumber)?.int64Value
        {
          await MainActor.run { [weak self] in
            self?.syncFileStatsAfterTagWrite(id: id, fileSize: size, modified: mtime)
          }
        }
      }
    }
    return updated
  }

  @discardableResult
  func batchUpdateTrackMetadata(ids: [String], artist: String?, album: String?) -> Int {
    let cleanArtist = artist?.trimmingCharacters(in: .whitespacesAndNewlines)
    let cleanAlbum = album?.trimmingCharacters(in: .whitespacesAndNewlines)
    let resolvedArtist = cleanArtist.map { $0.isEmpty ? "Unknown Artist" : $0 }
    let resolvedAlbum = cleanAlbum.map { $0.isEmpty ? "Unknown Album" : $0 }
    guard resolvedArtist != nil || resolvedAlbum != nil else { return 0 }

    var uniqueIDs: [String] = []
    var seenIDs = Set<String>()
    for id in ids {
      if seenIDs.insert(id).inserted {
        uniqueIDs.append(id)
      }
    }
    guard !uniqueIDs.isEmpty else { return 0 }

    var updatedTracks = tracks
    let indexByID = Dictionary(
      updatedTracks.enumerated().map { ($0.element.id, $0.offset) },
      uniquingKeysWith: { first, _ in first })

    var changedTracks: [Track] = []
    var pendingFileWrites: [(id: String, url: URL)] = []

    for id in uniqueIDs {
      guard let index = indexByID[id] else { continue }
      let existing = updatedTracks[index]

      var override = metadataOverrides[id] ?? TrackMetadataOverride()
      var updated = existing
      if let resolvedArtist {
        override.artist = resolvedArtist
        updated.artist = resolvedArtist
        updated.albumArtist = resolvedArtist
      }
      if let resolvedAlbum {
        override.album = resolvedAlbum
        updated.album = resolvedAlbum
      }
      updated.metadataOrigin = .userOverride
      metadataOverrides[id] = override
      updatedTracks[index] = updated
      changedTracks.append(updated)

      if let fileURL = url(for: updated) {
        pendingFileWrites.append((id, fileURL))
      }
    }

    guard !changedTracks.isEmpty else { return 0 }
    tracks = updatedTracks
    saveLibrary()
    for track in changedTracks {
      onTrackUpdated?(track)
    }

    if !pendingFileWrites.isEmpty {
      let payload = AudioTagWriter.Payload(
        title: nil,
        artist: resolvedArtist,
        album: resolvedAlbum,
        genre: nil,
        artworkData: nil,
        albumArtist: resolvedArtist
      )
      let fileItems = pendingFileWrites
      Task.detached(priority: .utility) { [weak self] in
        var collected: [(id: String, size: Int64, modified: Date)] = []
        for item in fileItems {
          let wrote = await AudioTagWriter.write(payload, to: item.url)
          if wrote,
            let attrs = try? FileManager.default.attributesOfItem(atPath: item.url.path),
            let mtime = attrs[.modificationDate] as? Date,
            let size = (attrs[.size] as? NSNumber)?.int64Value
          {
            collected.append((item.id, size, mtime))
          }
        }
        let completedUpdates = collected
        guard !completedUpdates.isEmpty else { return }
        await MainActor.run { [weak self] in
          self?.applyFileStatsUpdates(completedUpdates)
        }
      }
    }

    return changedTracks.count
  }

  private func applyFileStatsUpdates(_ updates: [(id: String, size: Int64, modified: Date)]) {
    var current = tracks
    var touched = false
    for entry in updates {
      if let idx = current.firstIndex(where: { $0.id == entry.id }) {
        current[idx].fileSize = entry.size
        current[idx].modified = entry.modified
        touched = true
      }
    }
    if touched {
      tracks = current
      saveLibrary()
    }
  }

  private func syncFileStatsAfterTagWrite(id: String, fileSize: Int64, modified: Date) {
    guard let index = tracks.firstIndex(where: { $0.id == id }) else { return }
    tracks[index].fileSize = fileSize
    tracks[index].modified = modified
    saveLibrary()
  }

  func folderContents(root: UUID, path: String) -> (folders: [String], tracks: [Track]) {
    let normPath = LibraryRoot.normalizeFolderPath(path)
    let rootTracks = tracks.filter { $0.rootID == root }
    let prefix = normPath.isEmpty ? "" : normPath + "/"
    var folders = Set<String>()
    var direct: [Track] = []
    for track in rootTracks where track.relativePath.hasPrefix(prefix) {
      let rest = track.relativePath.dropFirst(prefix.count)
      if let slash = rest.firstIndex(of: "/") {
        folders.insert(String(rest[..<slash]))
      } else {
        direct.append(track)
      }
    }
    return (
      folders.sorted { $0.localizedStandardCompare($1) == .orderedAscending },
      direct.sorted { $0.fileName.localizedStandardCompare($1.fileName) == .orderedAscending }
    )
  }

  func tracks(under root: UUID, path: String) -> [Track] {
    let prefix = path.isEmpty ? "" : path + "/"
    return tracks.filter { $0.rootID == root && $0.relativePath.hasPrefix(prefix) }
      .sorted { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
  }

  // MARK: Folder sorting & custom reordering

  static func folderKey(rootID: UUID, path: String) -> String {
    "\(rootID.uuidString)::\(LibraryRoot.normalizeFolderPath(path))"
  }

  func folderSortOrder(root: UUID, path: String) -> TrackSortOrder {
    folderOrders[Self.folderKey(rootID: root, path: path)]?.sortOrder ?? .custom
  }

  func setFolderSortOrder(_ order: TrackSortOrder, root: UUID, path: String) {
    let key = Self.folderKey(rootID: root, path: path)
    var state = folderOrders[key] ?? FolderOrderState()
    state.sortOrder = order
    folderOrders[key] = state
    saveLibrary()
  }

  func orderedFolderTracks(root: UUID, path: String, history: PlayHistoryStore? = nil) -> [Track] {
    let direct = folderContents(root: root, path: path).tracks
    let key = Self.folderKey(rootID: root, path: path)
    let state = folderOrders[key] ?? FolderOrderState()
    switch state.sortOrder {
    case .custom:
      guard !state.customTrackIDs.isEmpty else { return direct }
      let byTrackID = Dictionary(
        direct.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
      var ordered: [Track] = []
      var seen = Set<String>()
      for id in state.customTrackIDs {
        if let track = byTrackID[id], seen.insert(id).inserted {
          ordered.append(track)
        }
      }
      for track in direct where !seen.contains(track.id) {
        ordered.append(track)
      }
      return ordered
    default:
      return TrackSorter.sort(
        direct,
        by: state.sortOrder,
        playCount: { history?.count(for: $0) ?? 0 },
        lastPlayed: { history?.lastPlayed(for: $0) }
      )
    }
  }

  func orderedTracks(under root: UUID, path: String, history: PlayHistoryStore? = nil) -> [Track] {
    let direct = orderedFolderTracks(root: root, path: path, history: history)
    let subfolders = folderContents(root: root, path: path).folders
    var result = direct
    for child in subfolders {
      let childPath = path.isEmpty ? child : "\(path)/\(child)"
      result.append(contentsOf: orderedTracks(under: root, path: childPath, history: history))
    }
    return result
  }

  func moveFolderTracks(
    root: UUID, path: String, currentTrackIDs: [String], from source: IndexSet, to destination: Int
  ) {
    var reordered = currentTrackIDs
    reordered.move(fromOffsets: source, toOffset: destination)
    let key = Self.folderKey(rootID: root, path: path)
    folderOrders[key] = FolderOrderState(sortOrder: .custom, customTrackIDs: reordered)
    saveLibrary()
  }

  func search(_ query: String, field: SearchField = .keyword) -> [Track] {
    let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !needle.isEmpty else { return [] }
    switch field {
    case .keyword:
      return tracks.filter {
        $0.title.localizedStandardContains(needle)
          || $0.artist.localizedStandardContains(needle)
          || $0.album.localizedStandardContains(needle)
          || $0.displayGenre.localizedStandardContains(needle)
      }
    case .artist:
      return tracks.filter { track in
        ArtistSplitter.split(track.artist, settings: artistSplitSettings).contains {
          $0.compare(needle, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }
      }
    case .album:
      return tracks.filter {
        $0.album.compare(needle, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
      }
    case .genre:
      return tracks.filter { track in
        GenreSplitter.split(track.displayGenre, settings: genreSplitSettings).contains {
          $0.compare(needle, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }
      }
    }
  }

  // MARK: Favourites and playlists

  func isFavourite(_ id: String) -> Bool { favourites.contains(id) }

  func toggleFavourite(_ id: String) {
    if favourites.contains(id) {
      favourites.remove(id)
      favouritesOrder.removeAll { $0 == id }
    } else {
      favourites.insert(id)
      if !favouritesOrder.contains(id) {
        favouritesOrder.append(id)
      }
    }
    savePlaylists()
  }

  func orderedFavourites(history: PlayHistoryStore? = nil) -> [Track] {
    let favTracks = tracks.filter { favourites.contains($0.id) }
    switch favouritesSortOrder {
    case .custom:
      guard !favouritesOrder.isEmpty else { return favTracks }
      let map = Dictionary(favTracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
      var ordered: [Track] = []
      var seen = Set<String>()
      for id in favouritesOrder {
        if let t = map[id], seen.insert(id).inserted { ordered.append(t) }
      }
      for t in favTracks where !seen.contains(t.id) { ordered.append(t) }
      return ordered
    default:
      return TrackSorter.sort(
        favTracks,
        by: favouritesSortOrder,
        playCount: { history?.count(for: $0) ?? 0 },
        lastPlayed: { history?.lastPlayed(for: $0) }
      )
    }
  }

  func sortFavourites(by order: TrackSortOrder, history: PlayHistoryStore? = nil) {
    if order != .custom {
      favouritesOrder = orderedFavourites(history: nil).map(\.id)
    }
    favouritesSortOrder = order
    if order != .custom {
      favouritesOrder = TrackSorter.sort(
        tracks.filter { favourites.contains($0.id) },
        by: order,
        playCount: { history?.count(for: $0) ?? 0 },
        lastPlayed: { history?.lastPlayed(for: $0) }
      ).map(\.id)
    }
    savePlaylists()
  }

  func moveFavourites(currentTrackIDs: [String], from source: IndexSet, to destination: Int) {
    var reordered = currentTrackIDs
    reordered.move(fromOffsets: source, toOffset: destination)
    favouritesOrder = reordered
    favouritesSortOrder = .custom
    savePlaylists()
  }

  @discardableResult
  func createPlaylist(name: String) -> UUID {
    let playlist = Playlist(id: UUID(), name: name, trackIDs: [])
    playlists.append(playlist)
    savePlaylists()
    return playlist.id
  }

  private func updatePlaylist(_ id: UUID, _ body: (inout Playlist) -> Void) {
    guard let index = playlists.firstIndex(where: { $0.id == id }) else { return }
    body(&playlists[index])
    savePlaylists()
  }

  func renamePlaylist(_ id: UUID, to name: String) { updatePlaylist(id) { $0.name = name } }

  func deletePlaylist(_ id: UUID) {
    playlists.removeAll { $0.id == id }
    savePlaylists()
  }

  func add(_ ids: [String], toPlaylist id: UUID) {
    updatePlaylist(id) { $0.trackIDs.append(contentsOf: ids) }
  }

  func removeFromPlaylist(_ id: UUID, at offsets: IndexSet) {
    updatePlaylist(id) { playlist in
      for index in offsets.reversed() where playlist.trackIDs.indices.contains(index) {
        playlist.trackIDs.remove(at: index)
      }
    }
  }

  func restorePlaylistTracks(_ id: UUID, trackIDs: [String]) {
    updatePlaylist(id) { playlist in
      playlist.trackIDs = trackIDs
    }
  }

  func sortPlaylist(_ id: UUID, by order: TrackSortOrder, history: PlayHistoryStore? = nil) {
    updatePlaylist(id) { playlist in
      if order != .custom {
        let orderIndices = TrackSorter.sortedIndexOrder(
          for: playlist.trackIDs,
          tracksByID: byID,
          by: order,
          playCount: { history?.count(for: $0) ?? 0 },
          lastPlayed: { history?.lastPlayed(for: $0) }
        )
        playlist.trackIDs = orderIndices.map { playlist.trackIDs[$0] }
      }
      playlist.sortOrder = order
    }
  }

  func movePlaylistTracks(_ id: UUID, from source: IndexSet, to destination: Int) {
    updatePlaylist(id) { playlist in
      let moved = source.filter { playlist.trackIDs.indices.contains($0) }.map {
        playlist.trackIDs[$0]
      }
      var remaining = playlist.trackIDs.enumerated().filter { !source.contains($0.offset) }.map(
        \.element)
      let insertAt = destination - source.filter { $0 < destination }.count
      remaining.insert(contentsOf: moved, at: min(max(insertAt, 0), remaining.count))
      playlist.trackIDs = remaining
      playlist.sortOrder = .custom
    }
  }
}

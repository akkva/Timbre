import Foundation
import Observation

enum LyricsSourceKind: Codable, Equatable, Hashable, Identifiable, Sendable {
  case localFile
  case netease
  case kugou
  case qqmusic
  case lrclib
  case ext(id: String)

  var id: String {
    switch self {
    case .localFile: "local"
    case .netease: CloudLyricsProviderID.netease
    case .kugou: CloudLyricsProviderID.kugou
    case .qqmusic: CloudLyricsProviderID.qqmusic
    case .lrclib: CloudLyricsProviderID.lrclib
    case .ext(let id): "ext.\(id)"
    }
  }
}

struct LyricsSourcePriorityItem: Codable, Equatable, Identifiable, Sendable {
  let kind: LyricsSourceKind
  var isEnabled: Bool
  var id: String { kind.id }
}

@MainActor @Observable
final class LyricsPreferencesStore {
  private static let storageKey = "lyrics.preferences.v1"
  private var isReloading = false

  var preferSyllableSynced: Bool = false {
    didSet {
      guard !isReloading else { return }
      save()
      postChangeNotification()
    }
  }

  var autoSearchLyrics: Bool = false {
    didSet {
      guard !isReloading else { return }
      save()
      postChangeNotification()
    }
  }

  var sources: [LyricsSourcePriorityItem] {
    didSet {
      guard !isReloading else { return }
      save()
      postChangeNotification()
    }
  }

  static var defaultSources: [LyricsSourcePriorityItem] {
    [
      .init(kind: .localFile, isEnabled: true),
      .init(kind: .kugou, isEnabled: true),
      .init(kind: .netease, isEnabled: true),
      .init(kind: .qqmusic, isEnabled: true),
      .init(kind: .lrclib, isEnabled: true),
    ]
  }

  init() {
    self.sources = Self.defaultSources
    reload()
  }

  func reload() {
    isReloading = true
    defer { isReloading = false }
    load()
  }

  func isEnabled(_ kind: LyricsSourceKind) -> Bool {
    sources.first(where: { $0.kind == kind })?.isEnabled ?? true
  }

  func enabledProviderIDsInOrder() -> [String] {
    sources.filter(\.isEnabled).compactMap { item in
      switch item.kind {
      case .localFile: nil
      default: item.id
      }
    }
  }

  func searchPreferences(extensions: [CloudLyricsExtensionDescriptor])
    -> CloudLyricsSearchPreferences
  {
    syncExtensions(extensions)
    return CloudLyricsSearchPreferences(
      preferSyllableSynced: preferSyllableSynced,
      enabledProviderIDsInOrder: enabledProviderIDsInOrder()
    )
  }

  func syncExtensions(_ extensions: [CloudLyricsExtensionDescriptor]) {
    let validIDs = Set(extensions.map { "ext.\($0.id)" })
    var next = sources.filter { item in
      if case .ext = item.kind { return validIDs.contains(item.id) }
      return true
    }
    for ext in extensions {
      let kind = LyricsSourceKind.ext(id: ext.id)
      if !next.contains(where: { $0.id == kind.id }) {
        next.append(.init(kind: kind, isEnabled: true))
      }
    }
    if next != sources {
      sources = next
    }
  }

  private func postChangeNotification() {
    NotificationCenter.default.post(name: .timbreLyricsDidChange, object: nil)
  }

  private func load() {
    guard let data = UserDefaults.standard.data(forKey: Self.storageKey),
      let decoded = try? JSONDecoder().decode(Payload.self, from: data)
    else { return }
    preferSyllableSynced = decoded.preferSyllableSynced
    autoSearchLyrics = decoded.autoSearchLyrics ?? false
    sources = decoded.sources.isEmpty ? Self.defaultSources : decoded.sources
  }

  private func save() {
    let payload = Payload(
      preferSyllableSynced: preferSyllableSynced,
      autoSearchLyrics: autoSearchLyrics,
      sources: sources
    )
    if let data = try? JSONEncoder().encode(payload) {
      UserDefaults.standard.set(data, forKey: Self.storageKey)
    }
  }

  private struct Payload: Codable {
    var preferSyllableSynced: Bool
    var autoSearchLyrics: Bool?
    var sources: [LyricsSourcePriorityItem]
  }
}

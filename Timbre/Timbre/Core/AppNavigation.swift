import Foundation
import Observation
import SwiftUI

enum AppTab: String, Hashable, CaseIterable {
  case folders, library, queues, stats
}

@MainActor @Observable
final class AppNavigation {
  nonisolated static let sidebarSelectionStorageKey = "appNavigation.sidebarSelection"
  nonisolated static let sidePanelStorageKey = "appNavigation.sidePanel"

  var selectedTab: AppTab = .queues
  var foldersPath = NavigationPath()
  var librarySection: LibraryView.Section = .songs
  var libraryPath = NavigationPath()
  var sidebarSelection: SidebarItem? {
    get {
      access(keyPath: \.sidebarSelection)
      return storedSidebarSelection
    }
    set {
      guard storedSidebarSelection != newValue else { return }
      withMutation(keyPath: \.sidebarSelection) {
        storedSidebarSelection = newValue
      }
      persistSidebarSelection()
    }
  }
  var sidebarDetailPath = NavigationPath()
  var isLyricsSourcesPresented = false
  var sidePanel: SidePanel? {
    get {
      access(keyPath: \.sidePanel)
      return storedSidePanel
    }
    set {
      guard storedSidePanel != newValue else { return }
      withMutation(keyPath: \.sidePanel) {
        storedSidePanel = newValue
      }
      persistSidePanel()
    }
  }
  var showPlayer = false
  var showCommandPalette = false
  var searchQuery = ""
  var searchField: SearchField = .keyword
  var isSearchPresented = false
  var searchFocusTrigger = 0
  var currentPageSearchFocusTrigger = 0
  @ObservationIgnored var suppressNextSidebarSelectionReset = false

  @ObservationIgnored private var storedSidebarSelection: SidebarItem?
  @ObservationIgnored private var storedSidePanel: SidePanel?
  @ObservationIgnored private nonisolated(unsafe) let defaults: UserDefaults?

  nonisolated init(defaults: UserDefaults? = nil) {
    self.defaults = defaults
    var initialSelection: SidebarItem = .songs
    var initialPanel: SidePanel? = nil
    if let defaults {
      if let rawSelection = defaults.string(forKey: Self.sidebarSelectionStorageKey),
        let restored = Self.sidebarItem(fromStorageKey: rawSelection)
      {
        initialSelection = restored
      }
      if let rawPanel = defaults.string(forKey: Self.sidePanelStorageKey),
        let restoredPanel = SidePanel(rawValue: rawPanel)
      {
        initialPanel = restoredPanel
      }
    }
    self.storedSidebarSelection = initialSelection
    self.storedSidePanel = initialPanel
  }

  func resetSidebarDetailPath() {
    isLyricsSourcesPresented = false
    if !sidebarDetailPath.isEmpty {
      sidebarDetailPath = NavigationPath()
    }
  }

  func selectSidebar(_ item: SidebarItem) {
    if sidebarSelection == item {
      resetSidebarDetailPath()
      return
    }
    clearEmptySearchPresentationIfLeavingSongs()
    resetSidebarDetailPath()
    sidebarSelection = item
  }

  func toggleSidePanel(_ panel: SidePanel) {
    sidePanel = (sidePanel == panel) ? nil : panel
  }

  func navigateToAlbum(_ album: LibraryStore.Album) {
    clearEmptySearchPresentationIfLeavingSongs()
    isLyricsSourcesPresented = false
    showPlayer = false
    selectedTab = .library
    librarySection = .albums
    var detailPath = NavigationPath()
    detailPath.append(album)
    if sidebarSelection != .albums {
      suppressNextSidebarSelectionReset = true
      sidebarSelection = .albums
    }
    sidebarDetailPath = detailPath
  }

  func navigateToArtist(_ artist: String) {
    clearEmptySearchPresentationIfLeavingSongs()
    isLyricsSourcesPresented = false
    showPlayer = false
    selectedTab = .library
    librarySection = .artists
    var detailPath = NavigationPath()
    detailPath.append(artist)
    if sidebarSelection != .artists {
      suppressNextSidebarSelectionReset = true
      sidebarSelection = .artists
    }
    sidebarDetailPath = detailPath
  }

  func navigateToGenre(_ genre: String) {
    clearEmptySearchPresentationIfLeavingSongs()
    isLyricsSourcesPresented = false
    showPlayer = false
    selectedTab = .library
    librarySection = .genres
    var detailPath = NavigationPath()
    detailPath.append(GenreRoute(name: genre))
    if sidebarSelection != .genres {
      suppressNextSidebarSelectionReset = true
      sidebarSelection = .genres
    }
    sidebarDetailPath = detailPath
  }

  func navigateToPlaylist(_ ref: PlaylistRef) {
    clearEmptySearchPresentationIfLeavingSongs()
    isLyricsSourcesPresented = false
    showPlayer = false
    selectedTab = .library
    librarySection = .playlists
    var tabPath = NavigationPath()
    tabPath.append(ref)
    libraryPath = tabPath
    switch ref {
    case .favourites:
      sidebarDetailPath = NavigationPath()
      sidebarSelection = .favourites
    case .user(let id):
      sidebarDetailPath = NavigationPath()
      sidebarSelection = .playlist(id)
    }
  }

  private func clearEmptySearchPresentationIfLeavingSongs() {
    if (sidebarSelection == .songs || librarySection == .songs)
      && searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    {
      isSearchPresented = false
    }
  }

  private func persistSidebarSelection() {
    guard let defaults,
      let selection = sidebarSelection,
      let key = Self.storageKey(for: selection)
    else {
      return
    }
    defaults.set(key, forKey: Self.sidebarSelectionStorageKey)
  }

  private func persistSidePanel() {
    guard let defaults else { return }
    if let sidePanel {
      defaults.set(sidePanel.rawValue, forKey: Self.sidePanelStorageKey)
    } else {
      defaults.removeObject(forKey: Self.sidePanelStorageKey)
    }
  }

  private nonisolated static func storageKey(for item: SidebarItem) -> String? {
    switch item {
    case .recentlyAdded: "recentlyAdded"
    case .songs: "songs"
    case .albums: "albums"
    case .artists: "artists"
    case .genres: "genres"
    case .playlists: "playlists"
    case .favourites: "favourites"
    case .queues: "songs"
    case .stats: "stats"
    case .settings: "settings"
    case .playlist: nil
    }
  }

  private nonisolated static func sidebarItem(fromStorageKey key: String) -> SidebarItem? {
    switch key {
    case "recentlyAdded": .recentlyAdded
    case "songs": .songs
    case "albums": .albums
    case "artists": .artists
    case "genres": .genres
    case "playlists": .playlists
    case "favourites": .favourites
    case "queues": .songs
    case "stats": .stats
    case "settings": .settings
    default: nil
    }
  }

  func requestSearchFocus() {
    let isInTopLevelRecentlyAdded =
      (sidebarSelection == .recentlyAdded)
      && sidebarDetailPath.isEmpty
      && libraryPath.isEmpty
    let isInTopLevelAlbums =
      (sidebarSelection == .albums || (selectedTab == .library && librarySection == .albums))
      && sidebarDetailPath.isEmpty
      && libraryPath.isEmpty
    let isInTopLevelArtists =
      (sidebarSelection == .artists || (selectedTab == .library && librarySection == .artists))
      && sidebarDetailPath.isEmpty
      && libraryPath.isEmpty
    let isInTopLevelGenres =
      (sidebarSelection == .genres || (selectedTab == .library && librarySection == .genres))
      && sidebarDetailPath.isEmpty
      && libraryPath.isEmpty

    if isInTopLevelRecentlyAdded || isInTopLevelAlbums || isInTopLevelArtists || isInTopLevelGenres
    {
      showPlayer = false
      currentPageSearchFocusTrigger += 1
    } else {
      openSearchFocus()
    }
  }

  func openSearchFocus() {
    isLyricsSourcesPresented = false
    selectedTab = .library
    librarySection = .songs
    libraryPath = NavigationPath()
    sidebarDetailPath = NavigationPath()
    sidebarSelection = .songs
    isSearchPresented = true
    searchFocusTrigger += 1
    showPlayer = false
  }

  func openSearch(query: String, field: SearchField) {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    isLyricsSourcesPresented = false
    searchField = field
    searchQuery = trimmed
    selectedTab = .library
    librarySection = .songs
    libraryPath = NavigationPath()
    sidebarDetailPath = NavigationPath()
    sidebarSelection = .songs
    isSearchPresented = true
    searchFocusTrigger += 1
    showPlayer = false
  }

  func updateSearchQueryFromUser(_ newValue: String) {
    if newValue != searchQuery {
      searchField = .keyword
      searchQuery = newValue
    }
  }

  func clearSearchFieldTag() {
    searchField = .keyword
  }
}

extension EnvironmentValues {
  @MainActor @Entry var appNavigation: AppNavigation = .init()
}

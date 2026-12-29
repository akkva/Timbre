import AppKit
import SwiftUI

enum AlbumSort: String, CaseIterable, Identifiable {
  case title = "Title"
  case artist = "Artist"
  case year = "Year"
  case genre = "Genre"
  case dateAdded = "Recently Added"

  var id: String { rawValue }

  @MainActor
  var localizedTitle: String { L10n.tr(rawValue) }
}

enum AlbumSortDirection: String, CaseIterable {
  case ascending
  case descending
}

private struct BatchDeleteRequest: Identifiable {
  let id = UUID()
  let tracks: [Track]
}

private struct DetailViewActivePreferenceKey: PreferenceKey {
  static let defaultValue: Bool = false
  static func reduce(value: inout Bool, nextValue: () -> Bool) {
    value = value || nextValue()
  }
}

private struct AlbumsInlineNavTitleModifier: ViewModifier {
  func body(content: Content) -> some View {
    content
  }
}

private struct EnlargedCapsuleButtonStyle: ButtonStyle {
  var isProminent: Bool = false
  var accentColor: Color = .accentColor
  var prominentForeground: Color = .white

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .padding(.horizontal, 14)
      .padding(.vertical, 6)
      .background {
        Capsule()
          .fill(isProminent ? accentColor : Color.secondary.opacity(0.22))
      }
      .foregroundStyle(isProminent ? prominentForeground : Color.primary)
      .opacity(configuration.isPressed ? 0.82 : 1.0)
  }
}

@MainActor
private enum NamedQueuePlaybackHelper {
  static func isActiveQueue(
    player: PlayerController,
    ids: [String],
    queueName: String
  ) -> Bool {
    guard !ids.isEmpty,
      let activeQueue = player.queues.active,
      activeQueue.name == queueName,
      let currentTrackID = player.currentTrack?.id
    else {
      return false
    }
    return ids.contains(currentTrackID)
  }

  static func isPlayingQueue(
    player: PlayerController,
    ids: [String],
    queueName: String
  ) -> Bool {
    player.isPlaying && isActiveQueue(player: player, ids: ids, queueName: queueName)
  }

  static func togglePlayPauseOrStart(
    player: PlayerController,
    ids: [String],
    queueName: String
  ) {
    guard !ids.isEmpty else { return }
    if isPlayingQueue(player: player, ids: ids, queueName: queueName) {
      player.pause()
    } else if isActiveQueue(player: player, ids: ids, queueName: queueName) {
      player.resume()
    } else {
      player.playInNamedQueue(ids, name: queueName, startAt: 0, shuffle: false)
    }
  }
}

private struct CompactPlayShuffleIconButtons: View {
  let ids: [String]
  let queueName: String

  @Environment(PlayerController.self) private var player
  @Environment(\.themeManager) private var themeManager

  private var isPlayingThisQueue: Bool {
    NamedQueuePlaybackHelper.isPlayingQueue(player: player, ids: ids, queueName: queueName)
  }

  var body: some View {
    HStack(spacing: 8) {
      Button {
        NamedQueuePlaybackHelper.togglePlayPauseOrStart(
          player: player,
          ids: ids,
          queueName: queueName
        )
      } label: {
        Image(systemName: isPlayingThisQueue ? "pause.fill" : "play.fill")
          .font(.subheadline.weight(.semibold))
          .frame(width: 28, height: 28)
          .background(themeManager.accentColor, in: Circle())
          .foregroundStyle(themeManager.prominentAccentForegroundColor)
      }
      .buttonStyle(.plain)
      .disabled(ids.isEmpty)
      .help(L10n.tr(isPlayingThisQueue ? "Pause" : "Play"))
      .accessibilityLabel(L10n.tr(isPlayingThisQueue ? "Pause" : "Play"))

      Button {
        let start = Int.random(in: 0..<max(ids.count, 1))
        player.playInNamedQueue(ids, name: queueName, startAt: start, shuffle: true)
      } label: {
        Image(systemName: "shuffle")
          .font(.subheadline.weight(.semibold))
          .frame(width: 28, height: 28)
          .background(Color.secondary.opacity(0.22), in: Circle())
          .foregroundStyle(.primary)
      }
      .buttonStyle(.plain)
      .disabled(ids.isEmpty)
      .help(L10n.tr("Shuffle"))
      .accessibilityLabel(L10n.tr("Shuffle"))
    }
  }
}

private struct UnifiedPlayShuffleCapsuleRow: View {
  let ids: [String]
  let queueName: String
  var alignment: HorizontalAlignment = .center

  @Environment(PlayerController.self) private var player
  @Environment(\.themeManager) private var themeManager

  private var isPlayingThisQueue: Bool {
    NamedQueuePlaybackHelper.isPlayingQueue(player: player, ids: ids, queueName: queueName)
  }

  private var playButton: some View {
    Button {
      NamedQueuePlaybackHelper.togglePlayPauseOrStart(
        player: player,
        ids: ids,
        queueName: queueName
      )
    } label: {
      DetailHeroButtonLabel(
        title: L10n.tr(isPlayingThisQueue ? "Pause" : "Play"),
        systemImage: isPlayingThisQueue ? "pause.fill" : "play.fill"
      )
    }
    .buttonStyle(
      EnlargedCapsuleButtonStyle(
        isProminent: true,
        accentColor: themeManager.accentColor,
        prominentForeground: themeManager.prominentAccentForegroundColor
      )
    )
    .disabled(ids.isEmpty)
  }

  private var shuffleButton: some View {
    Button {
      let start = Int.random(in: 0..<max(ids.count, 1))
      player.playInNamedQueue(ids, name: queueName, startAt: start, shuffle: true)
    } label: {
      DetailHeroButtonLabel(title: L10n.tr("Shuffle"), systemImage: "shuffle")
    }
    .buttonStyle(EnlargedCapsuleButtonStyle(isProminent: false))
    .disabled(ids.isEmpty)
  }

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 12) {
        playButton
        shuffleButton
      }
      VStack(alignment: alignment, spacing: 10) {
        playButton
        shuffleButton
      }
    }
  }
}

struct AlbumsView: View {

  @Environment(LibraryStore.self) private var library
  @Environment(PlayerController.self) private var player
  @Environment(\.lyricsStore) private var lyricsStore
  @Environment(\.languageManager) private var languageManager
  @Environment(\.themeManager) private var themeManager
  @Environment(\.appNavigation) private var navigation
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.toastManager) private var toastManager
  @AppStorage("albumSort") private var sort: AlbumSort = .title
  @AppStorage("albumSortDirection") private var sortDirection: AlbumSortDirection = .ascending
  @State private var availableWidth: CGFloat = 0

  @State private var cachedSortedAlbums: [LibraryStore.Album] = []
  @State private var cachedFilteredAlbums: [LibraryStore.Album] = []
  @State private var cachedSelectableIDs: [String] = []
  @State private var cachedSelectableIDSet: Set<String> = []

  @State private var isSelecting = false
  @State private var selectedAlbumIDs: Set<String> = []
  @State private var batchEditTarget: BatchEditTarget?
  @State private var batchDeleteRequest: BatchDeleteRequest?
  @State private var batchDeleteError: String?
  @State private var showCreatePlaylistSheet = false
  @State private var newPlaylistName = ""
  @State private var pendingPlaylistTrackIDs: [String] = []

  @State private var searchQuery = ""
  @State private var isSearchPresented = false
  @State private var isSearchExpanded = false
  @State private var searchFocusToken = 0
  @State private var lastHandledCurrentPageSearchTrigger = 0

  @State private var dismissEventMonitor: Any?
  @State private var childDetailActive = false
  @State private var inlineSearchFieldRef = WeakSearchFieldBox()

  private var trimmedQuery: String {
    searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var isSearchingLocal: Bool {
    !trimmedQuery.isEmpty
  }

  private var isSearchActive: Bool {
    isSearchExpanded || isSearchingLocal
  }

  private var isAnySearchVisible: Bool {
    isSearchActive
  }

  private var searchPrompt: String {
    L10n.tr("Search")
  }

  private var searchFieldWidth: CGFloat {
    if availableWidth < 340 { return 76 }
    if availableWidth < 400 { return 96 }
    if availableWidth < 460 { return 116 }
    if availableWidth < 520 { return 136 }
    if availableWidth < 620 { return 150 }
    return 210
  }

  private var usesFixedCardSize: Bool {
    StableCardGridLayout.usesFixedCardSize(
      availableWidth: availableWidth,
      compactMinimumWidth: StableCardGridLayout.albums.compactMinimumWidth
    )
  }

  private func ascending(_ a: String, _ b: String) -> Bool {
    a.localizedStandardCompare(b) == .orderedAscending
  }

  private func genre(for album: LibraryStore.Album) -> String {
    let tracks = library.tracks(album.trackIDs)
    return tracks.lazy.map(\.displayGenre).first { !$0.isEmpty } ?? ""
  }

  private func dateAdded(for album: LibraryStore.Album) -> Date {
    let tracks = library.tracks(album.trackIDs)
    return tracks.map(\.dateAdded).max() ?? .distantPast
  }

  private func computeSortedAlbums() -> [LibraryStore.Album] {
    let isDescending = sortDirection == .descending

    switch sort {
    case .title:
      return library.albums.sorted {
        let cmp = $0.title.localizedStandardCompare($1.title)
        if cmp != .orderedSame {
          return isDescending ? (cmp == .orderedDescending) : (cmp == .orderedAscending)
        }
        return ascending(L10n.displayArtist($0.artist), L10n.displayArtist($1.artist))
      }
    case .artist:
      return library.albums.sorted {
        let a0 = L10n.displayArtist($0.artist)
        let a1 = L10n.displayArtist($1.artist)
        if a0 != a1 {
          let cmp = a0.localizedStandardCompare(a1)
          return isDescending ? (cmp == .orderedDescending) : (cmp == .orderedAscending)
        }
        return ascending(L10n.displayAlbum($0.title), L10n.displayAlbum($1.title))
      }
    case .year:
      return library.albums.sorted {
        let y0 = ($0.year ?? 0) > 0 ? ($0.year ?? 0) : Int.min
        let y1 = ($1.year ?? 0) > 0 ? ($1.year ?? 0) : Int.min
        if y0 != y1 {
          return isDescending ? (y0 > y1) : (y0 < y1)
        }
        return ascending(L10n.displayAlbum($0.title), L10n.displayAlbum($1.title))
      }
    case .genre:
      return library.albums.sorted {
        let g0 = genre(for: $0)
        let g1 = genre(for: $1)
        if g0.isEmpty != g1.isEmpty { return !g0.isEmpty }
        if g0 != g1 {
          let cmp = g0.localizedStandardCompare(g1)
          return isDescending ? (cmp == .orderedDescending) : (cmp == .orderedAscending)
        }
        return ascending(L10n.displayAlbum($0.title), L10n.displayAlbum($1.title))
      }
    case .dateAdded:
      return library.albums.sorted {
        let d0 = dateAdded(for: $0)
        let d1 = dateAdded(for: $1)
        if d0 != d1 {
          return isDescending ? (d0 > d1) : (d0 < d1)
        }
        return ascending(L10n.displayAlbum($0.title), L10n.displayAlbum($1.title))
      }
    }
  }

  private func rebuildSortedCache() {
    cachedSortedAlbums = computeSortedAlbums()
    rebuildFilteredCache()
  }

  private func rebuildFilteredCache() {
    let base = cachedSortedAlbums
    let q = trimmedQuery
    let next: [LibraryStore.Album]
    if q.isEmpty {
      next = base
    } else {
      next = base.filter { album in
        album.title.localizedCaseInsensitiveContains(q)
          || L10n.displayAlbum(album.title).localizedCaseInsensitiveContains(q)
          || album.artist.localizedCaseInsensitiveContains(q)
          || L10n.displayArtist(album.artist).localizedCaseInsensitiveContains(q)
          || (album.year.map { String($0).contains(q) } ?? false)
      }
    }
    cachedFilteredAlbums = next
    cachedSelectableIDs = next.map(\.id)
    cachedSelectableIDSet = Set(cachedSelectableIDs)
  }

  private func orderedTrackIDs(for albumIDs: Set<String>, in albums: [LibraryStore.Album])
    -> [String]
  {
    guard !albumIDs.isEmpty else { return [] }
    var seen = Set<String>()
    var result: [String] = []
    for album in albums where albumIDs.contains(album.id) {
      for trackID in album.trackIDs where seen.insert(trackID).inserted {
        result.append(trackID)
      }
    }
    return result
  }

  private var sortMenu: some View {
    let localized = L10n.tr("Sort")
    return Menu {
      ForEach(AlbumSort.allCases) { option in
        Toggle(
          option.localizedTitle,
          isOn: Binding(
            get: { sort == option },
            set: { isOn in
              if isOn {
                sort = option
              }
            }
          )
        )
      }

      Divider()

      Toggle(
        L10n.tr("Ascending"),
        isOn: Binding(
          get: { sortDirection == .ascending },
          set: { isOn in
            if isOn {
              sortDirection = .ascending
            }
          }
        )
      )

      Toggle(
        L10n.tr("Descending"),
        isOn: Binding(
          get: { sortDirection == .descending },
          set: { isOn in
            if isOn {
              sortDirection = .descending
            }
          }
        )
      )
    } label: {
      Image(systemName: "arrow.up.arrow.down")
    }
    .help(localized)
    .accessibilityLabel(localized)
  }

  @ViewBuilder
  private func toolbarButton(
    systemImage: String,
    title: String,
    action: @escaping () -> Void
  ) -> some View {
    let localized = L10n.tr(title)
    Button(action: action) {
      Image(systemName: systemImage)
    }
    .help(localized)
    .accessibilityLabel(localized)
  }

  @ViewBuilder
  private func inlineToolbarSearch(searchText: Binding<String>) -> some View {
    if isSearchActive {
      MacSearchFieldRepresentable(
        placeholder: searchPrompt,
        text: searchText,
        shouldFocus: isSearchExpanded,
        focusToken: searchFocusToken,
        fieldBox: inlineSearchFieldRef,
        onFocusChange: { focused in
          if focused {
            isSearchPresented = true
          } else if !isSearchingLocal {
            isSearchPresented = false
            isSearchExpanded = false
          }
        },
        onEscape: {
          collapseSearch()
        }
      )
      .padding(.leading, 4)
      .frame(width: searchFieldWidth, height: 24)
    } else {
      toolbarButton(
        systemImage: "magnifyingglass",
        title: "Search"
      ) {
        expandSearch()
      }
    }
  }

  private func syncAvailableWidth(_ newWidth: CGFloat) {
    guard newWidth.isFinite, newWidth > 0 else { return }
    if availableWidth == 0 {
      availableWidth = newWidth
      return
    }
    guard abs(newWidth - availableWidth) >= 1.5 else { return }

    let oldUsesFixed = StableCardGridLayout.usesFixedCardSize(
      availableWidth: availableWidth,
      compactMinimumWidth: StableCardGridLayout.albums.compactMinimumWidth
    )
    let newUsesFixed = StableCardGridLayout.usesFixedCardSize(
      availableWidth: newWidth,
      compactMinimumWidth: StableCardGridLayout.albums.compactMinimumWidth
    )
    let oldCols = StableCardGridLayout.albums.columns(
      forAvailableWidth: availableWidth,
      usesFixedSize: oldUsesFixed
    ).count
    let newCols = StableCardGridLayout.albums.columns(
      forAvailableWidth: newWidth,
      usesFixedSize: newUsesFixed
    ).count

    let shouldAnimate =
      oldCols != newCols
      && StableCardGridLayout.albums.shouldAnimateColumnReflow(
        previousAvailableWidth: availableWidth,
        newAvailableWidth: newWidth,
        usesFixedSize: newUsesFixed
      )

    var transaction = Transaction()
    transaction.animation =
      shouldAnimate ? TimbreMotion.gridReflow(reduceMotion: reduceMotion) : nil
    withTransaction(transaction) {
      availableWidth = newWidth
    }
  }

  private func expandSearch() {
    isSearchPresented = true
    searchFocusToken += 1
    isSearchExpanded = true
    installDismissMonitorIfNeeded()
  }

  private func dismissSearchFromOutside() {
    resignSearchFirstResponder()
    if !isSearchingLocal {
      isSearchPresented = false
      isSearchExpanded = false
    } else {
      isSearchExpanded = false
    }
  }

  private func collapseSearch() {
    resignSearchFirstResponder()
    searchQuery = ""
    isSearchPresented = false
    isSearchExpanded = false
  }

  private func resignSearchFirstResponder() {
    let activeField: NSView? = inlineSearchFieldRef.field
    if let window = activeField?.window {
      if window.firstResponder === activeField
        || window.firstResponder === (activeField as? NSTextField)?.currentEditor()
      {
        window.makeFirstResponder(nil)
      }
    } else if let keyWindow = NSApp.keyWindow,
      let responder = keyWindow.firstResponder as? NSTextView,
      responder.isFieldEditor
    {
      keyWindow.makeFirstResponder(nil)
    }
  }

  private func activeSearchViewForHitTest() -> NSView? {
    if isSearchActive {
      return inlineSearchFieldRef.field
    }
    return nil
  }

  @MainActor
  private func installDismissMonitorIfNeeded() {
    removeDismissMonitor()
    guard isAnySearchVisible else { return }

    dismissEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
      guard let targetView = activeSearchViewForHitTest(),
        let targetWindow = targetView.window,
        event.window === targetWindow
      else {
        dismissSearchFromOutside()
        return event
      }

      let pointInWindow = event.locationInWindow
      let insideField = targetView.bounds.contains(targetView.convert(pointInWindow, from: nil))

      var insideEditor = false
      if let textField = targetView as? NSTextField,
        let editor = textField.currentEditor() as? NSView
      {
        insideEditor = editor.bounds.contains(editor.convert(pointInWindow, from: nil))
      }

      if !insideField && !insideEditor {
        dismissSearchFromOutside()
      }
      return event
    }
  }

  @MainActor
  private func removeDismissMonitor() {
    if let monitor = dismissEventMonitor {
      NSEvent.removeMonitor(monitor)
      dismissEventMonitor = nil
    }
  }

  private func handleViewAppear() {
    rebuildSortedCache()
    if isSearchPresented || isSearchingLocal {
      isSearchExpanded = true
    }
    installDismissMonitorIfNeeded()
  }

  private func handleViewDisappear() {
    removeDismissMonitor()
    if !isSearchPresented && !isSearchingLocal {
      isSearchExpanded = false
    }
  }

  private func handleSearchStateChange() {
    if isSearchPresented {
      isSearchExpanded = true
    } else if !isSearchingLocal {
      isSearchExpanded = false
    }
    installDismissMonitorIfNeeded()
  }

  private func exitSelectionMode() {
    isSelecting = false
    selectedAlbumIDs.removeAll()
  }

  private var batchDeleteDialogTitle: String {
    guard let tracks = batchDeleteRequest?.tracks, !tracks.isEmpty else { return "" }
    if tracks.count == 1, let first = tracks.first {
      return L10n.tr("Remove “%@”?", first.title)
    }
    return L10n.tr("Remove %@?", L10n.songCount(tracks.count))
  }

  private func batchDeleteDialogMessage(for tracks: [Track]) -> String {
    if tracks.count == 1, let track = tracks.first {
      let location = library.displayLocation(for: track)
      return
        "\(L10n.tr("File Name")): \(track.fileName)\n\(L10n.tr("Location")): \(location)\n\n\(L10n.tr("Moves the file to the Trash."))"
    }
    return L10n.tr("Moves the file to the Trash.")
  }

  private func addTracksToFavourites(_ ids: [String]) {
    for id in ids where !library.isFavourite(id) {
      library.toggleFavourite(id)
    }
  }

  private func moveTracksToTrash(_ tracks: [Track]) {
    var errors: [String] = []
    var deletedCount = 0
    for track in tracks {
      do {
        try library.deleteTrackFile(track.id)
        lyricsStore.removeImported(trackID: track.id)
        NotificationCenter.default.post(name: .timbreLyricsDidChange, object: track.id)
        deletedCount += 1
      } catch {
        errors.append(error.localizedDescription)
      }
    }
    if deletedCount > 0 {
      toastManager.show(L10n.tr("Moved to Trash"), systemImage: "trash")
    }
    if !errors.isEmpty {
      batchDeleteError = errors.joined(separator: "\n")
    }
  }

  var body: some View {
    let searchTextBinding = Binding<String>(
      get: { searchQuery },
      set: { searchQuery = $0 }
    )
    let albumsToShow = cachedFilteredAlbums
    let selectableAlbumIDs = cachedSelectableIDs
    let validSelectedAlbumIDs =
      isSelecting ? selectedAlbumIDs.intersection(cachedSelectableIDSet) : []
    let allSelected =
      !selectableAlbumIDs.isEmpty && validSelectedAlbumIDs.count == selectableAlbumIDs.count
    let selectedOrderedTrackIDs =
      isSelecting
      ? orderedTrackIDs(for: validSelectedAlbumIDs, in: albumsToShow)
      : []

    ScrollView {
      VStack(spacing: 0) {
        if library.albums.isEmpty {
          ContentUnavailableView(
            L10n.tr("No Albums Yet"),
            systemImage: "square.stack",
            description: Text(L10n.tr("Albums appear once your library has songs."))
          )
          .padding(.top, 80)
        } else if albumsToShow.isEmpty {
          ContentUnavailableView.search(text: trimmedQuery)
            .padding(.top, 80)
        } else {
          AlbumGrid(
            albums: albumsToShow,
            availableWidth: availableWidth,
            centered: true,
            showsArtistSubtitle: true,
            cursorSyncToken: lastHandledCurrentPageSearchTrigger,
            onSelectArtist: { artist in
              navigation.navigateToArtist(artist)
            },
            isSelecting: isSelecting,
            selectedAlbumIDs: validSelectedAlbumIDs,
            onToggleAlbumSelection: { album in
              if selectedAlbumIDs.contains(album.id) {
                selectedAlbumIDs.remove(album.id)
              } else {
                selectedAlbumIDs.insert(album.id)
              }
            }
          )
          .padding(.horizontal, 16)
          .padding(.top, 8)
        }
      }
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if isSelecting {
        BatchSelectionBottomBar(
          selectedCount: validSelectedAlbumIDs.count,
          totalCount: selectableAlbumIDs.count,
          playlists: library.playlists,
          onToggleSelectAll: {
            if allSelected {
              selectedAlbumIDs.removeAll()
            } else {
              selectedAlbumIDs = cachedSelectableIDSet
            }
          },
          onAddToFavourites: {
            guard !selectedOrderedTrackIDs.isEmpty else { return }
            addTracksToFavourites(selectedOrderedTrackIDs)
            exitSelectionMode()
          },
          onAddToPlaylist: { playlistID in
            guard !selectedOrderedTrackIDs.isEmpty else { return }
            library.add(selectedOrderedTrackIDs, toPlaylist: playlistID)
            exitSelectionMode()
          },
          onCreatePlaylistAndAdd: {
            guard !selectedOrderedTrackIDs.isEmpty else { return }
            pendingPlaylistTrackIDs = selectedOrderedTrackIDs
            newPlaylistName = ""
            showCreatePlaylistSheet = true
          },
          onDelete: {
            let selectedTracks = selectedOrderedTrackIDs.compactMap { library.track($0) }
            guard !selectedTracks.isEmpty else { return }
            batchDeleteRequest = BatchDeleteRequest(tracks: selectedTracks)
          },
          onDone: {
            exitSelectionMode()
          }
        )
      } else {
        Color.clear
          .frame(height: SidebarRootView.floatingPlayerBottomClearance)
          .allowsHitTesting(false)
      }
    }
    .confirmationDialog(
      batchDeleteDialogTitle,
      isPresented: Binding(
        get: { batchDeleteRequest != nil },
        set: { if !$0 { batchDeleteRequest = nil } }
      ),
      titleVisibility: .visible,
      presenting: batchDeleteRequest
    ) { request in
      Button(L10n.tr("Move to Trash"), role: .destructive) {
        moveTracksToTrash(request.tracks)
        batchDeleteRequest = nil
        exitSelectionMode()
      }
      Button(L10n.tr("Cancel"), role: .cancel) {}
    } message: { request in
      Text(batchDeleteDialogMessage(for: request.tracks))
    }
    .alert(
      L10n.tr("Couldn’t Delete"),
      isPresented: Binding(
        get: { batchDeleteError != nil }, set: { if !$0 { batchDeleteError = nil } })
    ) {
      Button(L10n.tr("OK"), role: .cancel) {}
    } message: {
      Text(batchDeleteError ?? "")
    }
    .sheet(isPresented: $showCreatePlaylistSheet) {
      VStack(spacing: 14) {
        Text(L10n.tr("New Playlist"))
          .font(.headline)
        TextField(L10n.tr("Playlist Name"), text: $newPlaylistName)
          .textFieldStyle(.roundedBorder)
        HStack {
          Button(L10n.tr("Cancel")) {
            showCreatePlaylistSheet = false
            pendingPlaylistTrackIDs = []
          }
          Spacer()
          Button(L10n.tr("Create")) {
            let trimmed = newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines)
            let finalName = trimmed.isEmpty ? L10n.tr("Untitled Playlist") : trimmed
            let playlistID = library.createPlaylist(name: finalName)
            if !pendingPlaylistTrackIDs.isEmpty {
              library.add(pendingPlaylistTrackIDs, toPlaylist: playlistID)
            }
            pendingPlaylistTrackIDs = []
            showCreatePlaylistSheet = false
            exitSelectionMode()
          }
          .buttonStyle(.borderedProminent)
        }
      }
      .padding(20)
      .frame(minWidth: 300)
    }
    .sheet(item: $batchEditTarget) { target in
      BatchEditSheet(trackIDs: target.trackIDs, library: library) {
        exitSelectionMode()
      }
      .environment(library)
      .environment(\.languageManager, languageManager)
      .environment(\.locale, languageManager.effectiveLocale)
      .applyTheme(themeManager)
    }
    .onGeometryChange(for: CGFloat.self) { proxy in
      StableCardGridLayout.availableContentWidth(
        containerWidth: proxy.size.width,
        horizontalPadding: 16
      )
    } action: { newWidth in
      syncAvailableWidth(newWidth)
    }
    .onPreferenceChange(DetailViewActivePreferenceKey.self) { active in
      childDetailActive = active
    }
    .overlay(alignment: .bottom) {
      if !childDetailActive && navigation.sidebarDetailPath.isEmpty && navigation.libraryPath.isEmpty {
        BottomFadeMask(height: isSelecting ? 112 : 96)
          .allowsHitTesting(false)
      }
    }
    .navigationTitle(L10n.tr("Albums"))
    .modifier(AlbumsInlineNavTitleModifier())
    .toolbar {
      ToolbarItemGroup(placement: .automatic) {
        if !selectableAlbumIDs.isEmpty {
          if isSelecting {
            toolbarButton(
              systemImage: allSelected ? "checklist.checked" : "checklist",
              title: allSelected ? "Deselect All" : "Select All"
            ) {
              if allSelected {
                selectedAlbumIDs.removeAll()
              } else {
                selectedAlbumIDs = cachedSelectableIDSet
              }
            }

            if !selectedOrderedTrackIDs.isEmpty {
              toolbarButton(
                systemImage: "tag",
                title: "Edit Tags"
              ) {
                batchEditTarget = BatchEditTarget(trackIDs: selectedOrderedTrackIDs)
              }
            }

            toolbarButton(systemImage: "xmark.circle", title: "Done") {
              exitSelectionMode()
            }
          } else {
            toolbarButton(systemImage: "checkmark.circle", title: "Select") {
              selectedAlbumIDs.removeAll()
              isSelecting = true
            }
          }
        }

        if !library.albums.isEmpty && !isSelecting {
          sortMenu
        }
        if !isSelecting {
          inlineToolbarSearch(searchText: searchTextBinding)
        }
      }
    }
    .modifier(
      SearchDismissLifecycleModifier(
        isSearchPresented: isSearchPresented,
        isSearchingLocal: isSearchingLocal,
        isAnySearchVisible: isAnySearchVisible,
        onAppearSync: handleViewAppear,
        onDisappearSync: handleViewDisappear,
        onMonitorStateChange: handleSearchStateChange
      )
    )
    .onAppear {
      lastHandledCurrentPageSearchTrigger = navigation.currentPageSearchFocusTrigger
      rebuildSortedCache()
    }
    .onChange(of: sort) { _, _ in
      rebuildSortedCache()
    }
    .onChange(of: sortDirection) { _, _ in
      rebuildSortedCache()
    }
    .onChange(of: searchQuery) { _, _ in
      rebuildFilteredCache()
    }
    .onChange(of: navigation.currentPageSearchFocusTrigger) { _, trigger in
      guard trigger != lastHandledCurrentPageSearchTrigger else { return }
      lastHandledCurrentPageSearchTrigger = trigger
      let isActiveAlbumsPage =
        (navigation.sidebarSelection == .albums)
        || (navigation.selectedTab == .library && navigation.librarySection == .albums)
      guard isActiveAlbumsPage,
        navigation.sidebarDetailPath.isEmpty,
        navigation.libraryPath.isEmpty
      else { return }
      if isSelecting {
        exitSelectionMode()
      }
      expandSearch()
    }
    .onChange(of: library.albums) { _, newAlbums in
      let validIDs = Set(newAlbums.map(\.id))
      selectedAlbumIDs.formIntersection(validIDs)
      if validIDs.isEmpty && isSelecting {
        exitSelectionMode()
      }
      rebuildSortedCache()
    }
  }
}

struct AlbumGrid: View {
  let albums: [LibraryStore.Album]
  var availableWidth: CGFloat? = nil
  var centered: Bool = false
  var showsArtistSubtitle: Bool = false
  var cursorSyncToken: Int = 0
  var onSelectAlbum: ((LibraryStore.Album) -> Void)? = nil
  var onSelectArtist: ((String) -> Void)? = nil
  var isSelecting: Bool = false
  var selectedAlbumIDs: Set<String> = []
  var onToggleAlbumSelection: ((LibraryStore.Album) -> Void)? = nil

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var measuredWidth: CGFloat = 0

  private var effectiveWidth: CGFloat {
    availableWidth ?? measuredWidth
  }

  private var usesFixedCardSize: Bool {
    StableCardGridLayout.usesFixedCardSize(
      availableWidth: effectiveWidth,
      compactMinimumWidth: StableCardGridLayout.albums.compactMinimumWidth
    )
  }

  var body: some View {
    let gridColumns = StableCardGridLayout.albums.columns(
      forAvailableWidth: effectiveWidth,
      usesFixedSize: usesFixedCardSize
    )
    let fixedCardWidth: CGFloat? =
      usesFixedCardSize
      ? StableCardGridLayout.albums.resolvedCardWidth(forAvailableWidth: effectiveWidth)
      : nil
    let fixedGridWidth: CGFloat? =
      usesFixedCardSize
      ? StableCardGridLayout.albums.resolvedGridWidth(forAvailableWidth: effectiveWidth)
      : nil

    LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 20) {
      ForEach(albums) { album in
        AlbumGridCard(
          album: album,
          artworkSize: fixedCardWidth,
          cornerRadius: 8,
          showsArtistSubtitle: showsArtistSubtitle,
          cursorSyncToken: cursorSyncToken,
          onSelectAlbum: onSelectAlbum,
          onSelectArtist: onSelectArtist,
          isSelecting: isSelecting,
          isSelected: selectedAlbumIDs.contains(album.id),
          onToggleSelection: {
            onToggleAlbumSelection?(album)
          }
        )
      }
    }
    .frame(maxWidth: centered ? (fixedGridWidth ?? .infinity) : .infinity, alignment: .leading)
    .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
    .onGeometryChange(for: CGFloat.self) {
      $0.size.width
    } action: { newWidth in
      guard availableWidth == nil else { return }
      guard newWidth.isFinite, newWidth > 0 else { return }
      if measuredWidth == 0 {
        measuredWidth = newWidth
        return
      }
      guard abs(newWidth - measuredWidth) >= 1.5 else { return }

      let oldUsesFixed = StableCardGridLayout.usesFixedCardSize(
        availableWidth: measuredWidth,
        compactMinimumWidth: StableCardGridLayout.albums.compactMinimumWidth
      )
      let newUsesFixed = StableCardGridLayout.usesFixedCardSize(
        availableWidth: newWidth,
        compactMinimumWidth: StableCardGridLayout.albums.compactMinimumWidth
      )
      let oldCols = StableCardGridLayout.albums.columns(
        forAvailableWidth: measuredWidth,
        usesFixedSize: oldUsesFixed
      ).count
      let newCols = StableCardGridLayout.albums.columns(
        forAvailableWidth: newWidth,
        usesFixedSize: newUsesFixed
      ).count
      let shouldAnimate =
        oldCols != newCols
        && StableCardGridLayout.albums.shouldAnimateColumnReflow(
          previousAvailableWidth: measuredWidth,
          newAvailableWidth: newWidth,
          usesFixedSize: newUsesFixed
        )

      var transaction = Transaction()
      transaction.animation =
        shouldAnimate ? TimbreMotion.gridReflow(reduceMotion: reduceMotion) : nil
      withTransaction(transaction) {
        measuredWidth = newWidth
      }
    }
  }
}

private enum AlbumCardShadow {
  static let color: Color = .black.opacity(0.1)
  static let radius: CGFloat = 2
  static let x: CGFloat = 0
  static let y: CGFloat = 0
}

private struct AlbumHoverLinkButton: View {
  let label: String
  let font: Font
  let baseColor: Color
  let hoverColor: Color
  var lineLimit: Int = 1
  var truncationMode: Text.TruncationMode = .tail
  var syncToken: Int = 0
  let action: () -> Void

  @State private var isHovered = false

  var body: some View {
    Button(action: action) {
      Text(label)
        .font(font)
        .foregroundStyle(isHovered ? hoverColor : baseColor)
        .lineLimit(lineLimit)
        .truncationMode(truncationMode)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .background {
      AlbumCardTrackingCursorRectView(
        cursor: .pointingHand,
        syncToken: syncToken,
        onHoverChange: { hovering in
          isHovered = hovering
        }
      )
      .allowsHitTesting(false)
    }
    .onDisappear {
      isHovered = false
    }
  }
}

private struct AlbumCardTrackingCursorRectView: NSViewRepresentable {
  let cursor: NSCursor
  let syncToken: Int
  let onHoverChange: (Bool) -> Void

  func makeNSView(context: Context) -> AlbumCardCursorTrackingNSView {
    let view = AlbumCardCursorTrackingNSView()
    view.cursor = cursor
    view.lastSyncToken = syncToken
    view.onHoverChange = onHoverChange
    return view
  }

  func updateNSView(_ nsView: AlbumCardCursorTrackingNSView, context: Context) {
    let tokenChanged = nsView.lastSyncToken != syncToken
    nsView.cursor = cursor
    nsView.lastSyncToken = syncToken
    nsView.onHoverChange = onHoverChange
    if tokenChanged {
      nsView.resyncCursorIfNeeded()
    }
  }
}

private final class AlbumCardCursorTrackingNSView: NSView {
  var cursor: NSCursor = .pointingHand
  var lastSyncToken: Int = 0
  var onHoverChange: ((Bool) -> Void)?
  private var trackingArea: NSTrackingArea?
  private var isMouseInside = false

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let trackingArea {
      removeTrackingArea(trackingArea)
    }
    let options: NSTrackingArea.Options = [
      .mouseEnteredAndExited,
      .cursorUpdate,
      .activeInKeyWindow,
      .inVisibleRect,
    ]
    let area = NSTrackingArea(rect: bounds, options: options, owner: self, userInfo: nil)
    addTrackingArea(area)
    trackingArea = area
  }

  override func resetCursorRects() {
    super.resetCursorRects()
    guard !bounds.isEmpty else { return }
    addCursorRect(bounds, cursor: cursor)
  }

  override func mouseEntered(with event: NSEvent) {
    guard !isMouseInside else { return }
    isMouseInside = true
    onHoverChange?(true)
    cursor.set()
  }

  override func mouseExited(with event: NSEvent) {
    guard isMouseInside else { return }
    isMouseInside = false
    onHoverChange?(false)
  }

  override func cursorUpdate(with event: NSEvent) {
    if isPointerInsideBounds() {
      isMouseInside = true
      onHoverChange?(true)
      cursor.set()
    } else {
      super.cursorUpdate(with: event)
    }
  }

  func resyncCursorIfNeeded() {
    guard let window, window.isKeyWindow else { return }
    let inside = isPointerInsideBounds()
    if inside != isMouseInside {
      isMouseInside = inside
      onHoverChange?(inside)
    }
    if inside {
      window.invalidateCursorRects(for: self)
      cursor.set()
    }
  }

  private func isPointerInsideBounds() -> Bool {
    guard let window, !bounds.isEmpty else { return false }
    let screenPoint = NSEvent.mouseLocation
    let windowPoint = window.convertPoint(fromScreen: screenPoint)
    let localPoint = convert(windowPoint, from: nil)
    return visibleRect.contains(localPoint)
  }
}

private struct AlbumGridCard: View {
  let album: LibraryStore.Album
  var artworkSize: CGFloat? = nil
  var cornerRadius: CGFloat = 8
  var showsArtistSubtitle: Bool = false
  var cursorSyncToken: Int = 0
  var onSelectAlbum: ((LibraryStore.Album) -> Void)? = nil
  var onSelectArtist: ((String) -> Void)? = nil
  var isSelecting: Bool = false
  var isSelected: Bool = false
  var onToggleSelection: (() -> Void)? = nil

  @Environment(PlayerController.self) private var player
  @Environment(\.themeManager) private var themeManager
  @State private var isHovered = false
  @State private var isPlayHovered = false

  private var yearDisplay: String {
    if let year = album.year, year > 0 {
      return String(year)
    }
    return ""
  }

  private var subtitleText: String {
    showsArtistSubtitle ? L10n.displayArtist(album.artist) : yearDisplay
  }

  private var playQueueName: String {
    "Album: \(album.title)"
  }

  private var isPlayingThisAlbum: Bool {
    NamedQueuePlaybackHelper.isPlayingQueue(
      player: player,
      ids: album.trackIDs,
      queueName: playQueueName
    )
  }

  private func toggleAlbumPlayback() {
    NamedQueuePlaybackHelper.togglePlayPauseOrStart(
      player: player,
      ids: album.trackIDs,
      queueName: playQueueName
    )
  }

  private func handleOpenAlbum() {
    onSelectAlbum?(album)
  }

  @ViewBuilder
  private func artworkContent(shape: RoundedRectangle) -> some View {
    ArtworkView(artworkKey: album.artworkKey, cornerRadius: cornerRadius)
      .clipShape(shape)
      .overlay {
        shape
          .strokeBorder(
            isSelecting && isSelected ? themeManager.accentColor : Color.primary.opacity(0.08),
            lineWidth: isSelecting && isSelected ? 2.5 : 0.5
          )
      }
      .contentShape(shape)
  }

  @ViewBuilder
  private var titleContent: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(L10n.displayAlbum(album.title))
        .font(.subheadline.weight(.medium))
        .lineLimit(1)
      if showsArtistSubtitle, !isSelecting, let onSelectArtist, !album.artist.isEmpty {
        AlbumHoverLinkButton(
          label: subtitleText,
          font: .footnote,
          baseColor: Color(nsColor: .secondaryLabelColor),
          hoverColor: .primary,
          lineLimit: 1,
          syncToken: cursorSyncToken,
          action: { onSelectArtist(album.artist) }
        )
      } else {
        Text(subtitleText)
          .font(.footnote)
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .contentShape(Rectangle())
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

    VStack(alignment: .leading, spacing: 6) {
      ZStack(alignment: .bottomTrailing) {
        if isSelecting {
          Button {
            onToggleSelection?()
          } label: {
            artworkContent(shape: shape)
          }
          .buttonStyle(.plain)
        } else if onSelectAlbum != nil {
          Button(action: handleOpenAlbum) {
            artworkContent(shape: shape)
          }
          .buttonStyle(.plain)
        } else {
          NavigationLink(value: album) {
            artworkContent(shape: shape)
          }
          .buttonStyle(.plain)
        }

        if isSelecting {
          Button {
            onToggleSelection?()
          } label: {
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
              .font(.title3.weight(.semibold))
              .foregroundStyle(isSelected ? themeManager.accentColor : .white)
              .padding(5)
              .background(.black.opacity(0.35), in: Circle())
              .shadow(color: .black.opacity(0.24), radius: 4, y: 1)
          }
          .buttonStyle(.plain)
          .padding(8)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
          .accessibilityLabel(L10n.tr(isSelected ? "Deselect" : "Select"))
        } else if !album.trackIDs.isEmpty {
          let isButtonVisible = isHovered || isPlayingThisAlbum
          Button(action: toggleAlbumPlayback) {
            Image(systemName: isPlayingThisAlbum ? "pause.fill" : "play.fill")
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(.white)
              .frame(width: 36, height: 36)
              .background(themeManager.accentColor, in: Circle())
              .shadow(color: .black.opacity(0.24), radius: 6, y: 2)
              .scaleEffect(isPlayHovered ? 1.08 : 1.0)
          }
          .buttonStyle(.borderless)
          .onHover { isPlayHovered = $0 }
          .help(L10n.tr(isPlayingThisAlbum ? "Pause" : "Play"))
          .accessibilityLabel(L10n.tr(isPlayingThisAlbum ? "Pause" : "Play"))
          .padding(10)
          .opacity(isButtonVisible ? 1 : 0)
          .allowsHitTesting(isButtonVisible)
        }
      }

      if isSelecting {
        Button {
          onToggleSelection?()
        } label: {
          titleContent
        }
        .buttonStyle(.plain)
      } else if onSelectAlbum != nil {
        Button(action: handleOpenAlbum) {
          titleContent
        }
        .buttonStyle(.plain)
      } else {
        NavigationLink(value: album) {
          titleContent
        }
        .buttonStyle(.plain)
      }
    }
    .frame(maxWidth: artworkSize, alignment: .leading)
    .onHover { isHovered = $0 }
    .contextMenu {
      if !isSelecting {
        TrackMenuItems(ids: album.trackIDs)
      }
    }
  }
}

enum HeroHeaderBackdropStyle: Equatable, Sendable {
  case album
  case artist
  case playlist
}

enum HeroHeaderBackdropLayout {
  static func clampedTopSafeArea(_ inset: CGFloat) -> CGFloat {
    guard inset.isFinite else { return 0 }
    return min(max(inset, 0), 160)
  }

  static func backdropHeight(
    for style: HeroHeaderBackdropStyle,
    usesWideHero: Bool,
    topSafeAreaInset: CGFloat
  ) -> CGFloat {
    let safeTop = clampedTopSafeArea(topSafeAreaInset)
    let contentHeight: CGFloat
    switch (style, usesWideHero) {
    case (.album, true):
      contentHeight = 236
    case (.album, false):
      contentHeight = 376
    case (.artist, true):
      contentHeight = 192
    case (.artist, false):
      contentHeight = 272
    case (.playlist, true):
      contentHeight = 236
    case (.playlist, false):
      contentHeight = 376
    }
    return safeTop + contentHeight
  }

  static func scrollOpacity(scrollOffset: CGFloat, backdropHeight: CGFloat) -> Double {
    guard scrollOffset.isFinite, backdropHeight.isFinite, backdropHeight > 0 else { return 1 }
    let clampedOffset = max(0, scrollOffset)
    let fadeDistance = max(120, backdropHeight * 0.65)
    return max(0, min(1, 1 - Double(clampedOffset / fadeDistance)))
  }

  static func scrollVerticalOffset(
    scrollOffset: CGFloat,
    backdropHeight: CGFloat,
    reduceMotion: Bool
  ) -> CGFloat {
    guard !reduceMotion, scrollOffset.isFinite, backdropHeight.isFinite, backdropHeight > 0 else {
      return 0
    }
    let clampedOffset = max(0, scrollOffset)
    return -min(clampedOffset * 0.35, backdropHeight * 0.5)
  }
}

struct DetailHeroButtonLabel: View {
  let title: String
  let systemImage: String

  var body: some View {
    HStack(spacing: 6) {
      Image(systemName: systemImage)
        .font(.subheadline.weight(.semibold))
      Text(title)
        .font(.subheadline.weight(.semibold))
    }
    .lineLimit(1)
    .fixedSize(horizontal: true, vertical: false)
  }
}

struct DetailScrollOffsetModifier: ViewModifier {
  @Binding var scrollOffset: CGFloat
  var maxTrackedOffset: CGFloat = 240

  func body(content: Content) -> some View {
    if #available(macOS 15.0, *) {
      content.onScrollGeometryChange(for: CGFloat.self) { geometry in
        let raw = max(0, geometry.contentOffset.y + geometry.contentInsets.top)
        if raw >= maxTrackedOffset {
          return maxTrackedOffset
        }
        return (raw * 2).rounded() / 2
      } action: { _, newOffset in
        if scrollOffset != newOffset {
          scrollOffset = newOffset
        }
      }
    } else {
      content
    }
  }
}

struct HeroHeaderBackdrop: View {
  let artworkKey: String?
  var fallbackColor: Color
  var height: CGFloat? = nil

  @Environment(LibraryStore.self) private var library
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var image: NSImage?

  var body: some View {
    let backdrop = ZStack(alignment: .top) {
      LinearGradient(
        colors: [fallbackColor.opacity(0.24), fallbackColor.opacity(0.06), .clear],
        startPoint: .top,
        endPoint: .bottom
      )

      if let image {
        Color.clear
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .overlay {
            Image(nsImage: image)
              .resizable()
              .scaledToFill()
              .blur(radius: 46)
              .saturation(1.25)
              .opacity(0.32)
              .scaleEffect(1.15)
          }
          .clipped()
          .mask(
            LinearGradient(
              colors: [.white, .white.opacity(0.65), .clear],
              startPoint: .top,
              endPoint: .bottom
            )
          )
      }
    }
    .clipped()
    .allowsHitTesting(false)
    .accessibilityHidden(true)
    .animation(TimbreMotion.contentChange(reduceMotion: reduceMotion), value: image != nil)
    .task(id: artworkKey) {
      guard let artworkKey else {
        image = nil
        return
      }
      image = library.artwork.image(forKey: artworkKey)
    }

    if let height {
      backdrop.frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .top)
    } else {
      backdrop.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
  }
}

struct ArtistAvatarView: View {
  let artist: String
  let artworkKey: String?
  var size: CGFloat = 44

  @Environment(LibraryStore.self) private var library
  @Environment(\.themeManager) private var themeManager
  @State private var image: NSImage?

  private var monogram: String {
    let display = L10n.displayArtist(artist).trimmingCharacters(in: .whitespacesAndNewlines)
    guard let first = display.first else { return "?" }
    return String(first).uppercased()
  }

  var body: some View {
    Group {
      if let image {
        Image(nsImage: image)
          .resizable()
          .scaledToFill()
      } else {
        ZStack {
          Circle()
            .fill(
              LinearGradient(
                colors: [
                  themeManager.accentColor.opacity(0.26), themeManager.accentColor.opacity(0.11),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
              )
            )
          Text(monogram)
            .font(.system(size: size * 0.42, weight: .semibold, design: .rounded))
            .foregroundStyle(themeManager.accentColor)
        }
      }
    }
    .frame(width: size, height: size)
    .clipShape(Circle())
    .overlay {
      Circle()
        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
    }
    .task(id: artworkKey) {
      guard let artworkKey else {
        image = nil
        return
      }
      image = library.artwork.image(forKey: artworkKey)
    }
  }
}


private enum DetailHeaderCollapse {
  static func progress(scrollOffset: CGFloat, start: CGFloat = 60, end: CGFloat = 190) -> CGFloat {
    guard scrollOffset.isFinite, scrollOffset > start else { return 0 }
    return min(1, (scrollOffset - start) / max(1, end - start))
  }
}

private struct StickyDetailHeader<Accessory: View>: View {
  let title: String
  let subtitle: String
  let artworkKey: String?
  let isArtistAvatar: Bool
  let artistNameForAvatar: String
  let trackIDs: [String]
  let queueName: String
  let progress: CGFloat
  var showsTitle: Bool = true
  var showsPlaybackControls: Bool = true
  var compactIconOnlyControls: Bool = false
  @ViewBuilder let accessory: () -> Accessory

  private var avatarSize: CGFloat {
    36 - 8 * progress
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 10) {
        if isArtistAvatar {
          ArtistAvatarView(
            artist: artistNameForAvatar,
            artworkKey: artworkKey,
            size: avatarSize
          )
        } else {
          ArtworkView(artworkKey: artworkKey, size: avatarSize, cornerRadius: 5)
        }

        VStack(alignment: .leading, spacing: 1) {
          if showsTitle {
            Text(title)
              .font(.system(size: 15.5 - 1.5 * progress, weight: .semibold))
              .lineLimit(1)
          }
          Text(subtitle)
            .font(showsTitle ? .caption : .subheadline.weight(.medium))
            .foregroundStyle(showsTitle ? .secondary : .primary)
            .lineLimit(1)
        }

        Spacer(minLength: 8)

        if showsPlaybackControls {
          if compactIconOnlyControls {
            CompactPlayShuffleIconButtons(ids: trackIDs, queueName: queueName)
              .fixedSize()
          } else {
            UnifiedPlayShuffleCapsuleRow(
              ids: trackIDs,
              queueName: queueName,
              alignment: .trailing
            )
            .fixedSize()
            .scaleEffect(1 - 0.1 * progress, anchor: .trailing)
          }
        }
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 8)

      accessory()

      Divider().opacity(0.6)
    }
    .background(.bar)
  }
}



struct AlbumDetailView: View {
  private static let rowInsets = EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16)
  private static let fullBleedRowInsets = EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0)

  let album: LibraryStore.Album
  @Environment(LibraryStore.self) private var library
  @Environment(PlayerController.self) private var player
  @Environment(\.lyricsStore) private var lyricsStore
  @Environment(\.languageManager) private var languageManager
  @Environment(\.themeManager) private var themeManager
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.toastManager) private var toastManager
  @State private var isSelecting = false
  @State private var selectedTrackIDs: Set<String> = []
  @State private var batchEditTarget: BatchEditTarget?
  @State private var batchDeleteRequest: BatchDeleteRequest?
  @State private var batchDeleteError: String?
  @State private var showCreatePlaylistSheet = false
  @State private var newPlaylistName = ""
  @State private var pendingPlaylistTrackIDs: [String] = []
  @State private var availableWidth: CGFloat = 0
  @State private var topSafeAreaInset: CGFloat = 0
  @State private var scrollOffset: CGFloat = 0
  @State private var cursorSyncToken: Int = 0

  private var usesWideHero: Bool {
    AppLayout.usesWideDetailHero(forWidth: availableWidth)
  }

  private func albumLabelAndCopyrightText(for album: LibraryStore.Album) -> String? {
    let label = album.recordLabel?.trimmingCharacters(in: .whitespacesAndNewlines)
    let copyright = album.copyright?.trimmingCharacters(in: .whitespacesAndNewlines)
    let validLabel = (label?.isEmpty == false) ? label : nil
    guard let validCopyright = (copyright?.isEmpty == false) ? copyright : nil else {
      return nil
    }

    if let validLabel {
      if validCopyright.localizedCaseInsensitiveContains(validLabel) {
        return validCopyright
      }
      if validLabel.localizedCaseInsensitiveContains(validCopyright) {
        return validLabel
      }
      return "\(validLabel) · \(validCopyright)"
    }
    return validCopyright
  }

  var body: some View {
    let album = library.albums.first { $0.id == self.album.id } ?? self.album
    let tracks = library.tracks(album.trackIDs)
    let selectableIDs = tracks.map(\.id)
    let allSelected =
      !selectableIDs.isEmpty && selectableIDs.allSatisfy { selectedTrackIDs.contains($0) }
    let totalDuration = tracks.reduce(0) { $0 + $1.duration }
    let queueName = "Album: \(album.title)"
    let backdropHeight = HeroHeaderBackdropLayout.backdropHeight(
      for: .album,
      usesWideHero: usesWideHero,
      topSafeAreaInset: topSafeAreaInset
    )
    let albumCollapse = DetailHeaderCollapse.progress(scrollOffset: scrollOffset)
    let showAlbumStickyHeader = scrollOffset > (usesWideHero ? 110 : 190)
    let footerText = albumLabelAndCopyrightText(for: album)
    let showsFooterInfo = footerText != nil && !tracks.isEmpty

    ZStack(alignment: .top) {
      HeroHeaderBackdrop(
        artworkKey: album.artworkKey,
        fallbackColor: themeManager.accentColor,
        height: backdropHeight
      )
      .opacity(
        HeroHeaderBackdropLayout.scrollOpacity(
          scrollOffset: scrollOffset, backdropHeight: backdropHeight)
      )
      .offset(
        y: HeroHeaderBackdropLayout.scrollVerticalOffset(
          scrollOffset: scrollOffset,
          backdropHeight: backdropHeight,
          reduceMotion: reduceMotion
        )
      )
      .ignoresSafeArea(.container, edges: .top)

      List {
        heroHeader(album: album, tracks: tracks, totalDuration: totalDuration, queueName: queueName)
          .opacity(Double(max(0, min(1, 1 - albumCollapse * 1.35))))
          .listRowSeparator(.hidden)
          .listRowInsets(EdgeInsets())
          .listRowBackground(Color.clear)

        if !usesWideHero {
          UnifiedPlayShuffleCapsuleRow(
            ids: album.trackIDs, queueName: queueName, alignment: .center
          )
          .opacity(showAlbumStickyHeader ? 0 : 1)
          .frame(maxWidth: .infinity, alignment: .center)
          .padding(.horizontal, Self.rowInsets.leading)
          .padding(.top, 2)
          .padding(.bottom, 12)
          .listRowSeparator(.hidden)
          .listRowInsets(EdgeInsets())
          .listRowBackground(Color.clear)
        }

        let trackDividerIndent: CGFloat = isSelecting ? 78 : 48
        let lastIndex = tracks.count - 1
        ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
          let isLastTrack: Bool = index == lastIndex
          let bottomPad: CGFloat = (isLastTrack && !showsFooterInfo) ? 16 : 0
          AlbumNarrowTrackRowView(
            trackNumber: track.trackNumber ?? (index + 1),
            track: track,
            rowInsets: Self.rowInsets,
            isSelected: selectedTrackIDs.contains(track.id),
            isSelecting: isSelecting,
            isAvailable: library.isAvailable(track),
            accentColor: themeManager.accentColor,
            showDivider: !isLastTrack,
            dividerIndent: trackDividerIndent,
            onSelect: {
              if isSelecting {
                if selectedTrackIDs.contains(track.id) {
                  selectedTrackIDs.remove(track.id)
                } else {
                  selectedTrackIDs.insert(track.id)
                }
              } else {
                player.playInNamedQueue(album.trackIDs, name: queueName, startAt: index)
              }
            }
          )
          .listRowSeparator(.hidden)
          .listRowInsets(Self.fullBleedRowInsets)
          .listRowBackground(Color.clear)
          .padding(.bottom, bottomPad)
        }

        if let footerText, showsFooterInfo {
          Text(footerText)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Self.rowInsets.leading)
            .padding(.top, 12)
            .padding(.bottom, 28)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
      }
      .listStyle(.plain)
      .hiddenScrollBackgroundIfThemed(themeManager)
      .onGeometryChange(for: CGFloat.self) {
        $0.size.width
      } action: {
        availableWidth = $0
      }
      .modifier(DetailScrollOffsetModifier(scrollOffset: $scrollOffset))
      .onChange(of: scrollOffset) { _, _ in
        cursorSyncToken += 1
      }
      .scrollContentBackground(.hidden)

      let albumMetadata = "\(L10n.songCount(tracks.count)) · \(formatTime(totalDuration))"
      StickyDetailHeader(
        title: L10n.displayAlbum(album.title),
        subtitle: "\(L10n.displayArtist(album.artist)) · \(albumMetadata)",
        artworkKey: album.artworkKey,
        isArtistAvatar: false,
        artistNameForAvatar: album.artist,
        trackIDs: album.trackIDs,
        queueName: queueName,
        progress: albumCollapse,
        showsPlaybackControls: true,
        compactIconOnlyControls: true
      ) {
        EmptyView()
      }
      .opacity(showAlbumStickyHeader ? 1 : 0)
      .offset(y: showAlbumStickyHeader ? 0 : -12)
      .allowsHitTesting(showAlbumStickyHeader)
      .animation(.snappy(duration: 0.2), value: showAlbumStickyHeader)
    }
    .onGeometryChange(for: CGFloat.self) {
      $0.safeAreaInsets.top
    } action: {
      topSafeAreaInset = $0
    }
    .modifier(AlbumsInlineNavTitleModifier())
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if isSelecting {
        let selectedOrderedIDs = selectableIDs.filter { selectedTrackIDs.contains($0) }
        BatchSelectionBottomBar(
          selectedCount: selectedTrackIDs.count,
          totalCount: selectableIDs.count,
          playlists: library.playlists,
          onToggleSelectAll: {
            if allSelected {
              selectedTrackIDs.removeAll()
            } else {
              selectedTrackIDs = Set(selectableIDs)
            }
          },
          onAddToFavourites: {
            guard !selectedOrderedIDs.isEmpty else { return }
            addTracksToFavourites(selectedOrderedIDs)
            exitSelectionMode()
          },
          onAddToPlaylist: { playlistID in
            guard !selectedOrderedIDs.isEmpty else { return }
            library.add(selectedOrderedIDs, toPlaylist: playlistID)
            exitSelectionMode()
          },
          onCreatePlaylistAndAdd: {
            guard !selectedOrderedIDs.isEmpty else { return }
            pendingPlaylistTrackIDs = selectedOrderedIDs
            newPlaylistName = ""
            showCreatePlaylistSheet = true
          },
          onDelete: {
            let selectedTracks = selectedOrderedIDs.compactMap { library.track($0) }
            guard !selectedTracks.isEmpty else { return }
            batchDeleteRequest = BatchDeleteRequest(tracks: selectedTracks)
          },
          onDone: {
            exitSelectionMode()
          }
        )
      } else {
        Color.clear
          .frame(height: SidebarRootView.floatingPlayerBottomClearance)
          .allowsHitTesting(false)
      }
    }
    .confirmationDialog(
      batchDeleteDialogTitle,
      isPresented: Binding(
        get: { batchDeleteRequest != nil },
        set: { if !$0 { batchDeleteRequest = nil } }
      ),
      titleVisibility: .visible,
      presenting: batchDeleteRequest
    ) { request in
      Button(L10n.tr("Move to Trash"), role: .destructive) {
        moveTracksToTrash(request.tracks)
        batchDeleteRequest = nil
        exitSelectionMode()
      }
      Button(L10n.tr("Cancel"), role: .cancel) {}
    } message: { request in
      Text(batchDeleteDialogMessage(for: request.tracks))
    }
    .alert(
      L10n.tr("Couldn’t Delete"),
      isPresented: Binding(
        get: { batchDeleteError != nil }, set: { if !$0 { batchDeleteError = nil } })
    ) {
      Button(L10n.tr("OK"), role: .cancel) {}
    } message: {
      Text(batchDeleteError ?? "")
    }
    .sheet(isPresented: $showCreatePlaylistSheet) {
      VStack(spacing: 14) {
        Text(L10n.tr("New Playlist"))
          .font(.headline)
        TextField(L10n.tr("Playlist Name"), text: $newPlaylistName)
          .textFieldStyle(.roundedBorder)
        HStack {
          Button(L10n.tr("Cancel")) {
            showCreatePlaylistSheet = false
            pendingPlaylistTrackIDs = []
          }
          Spacer()
          Button(L10n.tr("Create")) {
            let trimmed = newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines)
            let finalName = trimmed.isEmpty ? L10n.tr("Untitled Playlist") : trimmed
            let playlistID = library.createPlaylist(name: finalName)
            if !pendingPlaylistTrackIDs.isEmpty {
              library.add(pendingPlaylistTrackIDs, toPlaylist: playlistID)
            }
            pendingPlaylistTrackIDs = []
            showCreatePlaylistSheet = false
            exitSelectionMode()
          }
          .buttonStyle(.borderedProminent)
        }
      }
      .padding(20)
      .frame(minWidth: 300)
    }
    .toolbar {
      ToolbarItemGroup(placement: .automatic) {

        if !selectableIDs.isEmpty {
          if isSelecting {
            toolbarButton(
              systemImage: allSelected ? "checklist.checked" : "checklist",
              title: allSelected ? "Deselect All" : "Select All"
            ) {
              if allSelected {
                selectedTrackIDs.removeAll()
              } else {
                selectedTrackIDs = Set(selectableIDs)
              }
            }

            toolbarButton(systemImage: "xmark.circle", title: "Done") {
              exitSelectionMode()
            }
          } else {
            toolbarButton(systemImage: "checkmark.circle", title: "Select") {
              selectedTrackIDs.removeAll()
              isSelecting = true
            }
          }
        }

        Menu {
          if !selectableIDs.isEmpty {
            Button(L10n.tr("Edit All Songs' Tags…"), systemImage: "tag") {
              batchEditTarget = BatchEditTarget(trackIDs: selectableIDs)
            }
            Divider()
          }
          TrackMenuItems(ids: album.trackIDs)
        } label: {
          Image(systemName: "ellipsis.circle")
        }
        .help(L10n.tr("More"))
        .accessibilityLabel(L10n.tr("More"))
      }
    }
    .sheet(item: $batchEditTarget) { target in
      BatchEditSheet(trackIDs: target.trackIDs, library: library) {
        exitSelectionMode()
      }
      .environment(library)
      .environment(\.languageManager, languageManager)
      .environment(\.locale, languageManager.effectiveLocale)
      .applyTheme(themeManager)
    }
    .preference(key: DetailViewActivePreferenceKey.self, value: true)
    .overlay(alignment: .bottom) {
      BottomFadeMask(height: isSelecting ? 140 : 128)
        .allowsHitTesting(false)
    }
  }

  private func exitSelectionMode() {
    isSelecting = false
    selectedTrackIDs.removeAll()
  }

  private var batchDeleteDialogTitle: String {
    guard let tracks = batchDeleteRequest?.tracks, !tracks.isEmpty else { return "" }
    if tracks.count == 1, let first = tracks.first {
      return L10n.tr("Remove “%@”?", first.title)
    }
    return L10n.tr("Remove %@?", L10n.songCount(tracks.count))
  }

  private func batchDeleteDialogMessage(for tracks: [Track]) -> String {
    if tracks.count == 1, let track = tracks.first {
      let location = library.displayLocation(for: track)
      return
        "\(L10n.tr("File Name")): \(track.fileName)\n\(L10n.tr("Location")): \(location)\n\n\(L10n.tr("Moves the file to the Trash."))"
    }
    return L10n.tr("Moves the file to the Trash.")
  }

  private func addTracksToFavourites(_ ids: [String]) {
    for id in ids where !library.isFavourite(id) {
      library.toggleFavourite(id)
    }
  }

  private func moveTracksToTrash(_ tracks: [Track]) {
    var errors: [String] = []
    var deletedCount = 0
    for track in tracks {
      do {
        try library.deleteTrackFile(track.id)
        lyricsStore.removeImported(trackID: track.id)
        NotificationCenter.default.post(name: .timbreLyricsDidChange, object: track.id)
        deletedCount += 1
      } catch {
        errors.append(error.localizedDescription)
      }
    }
    if deletedCount > 0 {
      toastManager.show(L10n.tr("Moved to Trash"), systemImage: "trash")
    }
    if !errors.isEmpty {
      batchDeleteError = errors.joined(separator: "\n")
    }
  }

  @ViewBuilder
  private func toolbarButton(
    systemImage: String,
    title: String,
    action: @escaping () -> Void
  ) -> some View {
    let localized = L10n.tr(title)
    Button(action: action) {
      Image(systemName: systemImage)
    }
    .help(localized)
    .accessibilityLabel(localized)
  }

  @ViewBuilder
  private func heroHeader(
    album: LibraryStore.Album,
    tracks: [Track],
    totalDuration: TimeInterval,
    queueName: String
  ) -> some View {
    let metadata = "\(L10n.songCount(tracks.count)) · \(formatTime(totalDuration))"
    Group {
      if usesWideHero {
        HStack(alignment: .center, spacing: 22) {
          ArtworkView(artworkKey: album.artworkKey, size: 180, cornerRadius: 8)

          VStack(alignment: .leading, spacing: 8) {
            Text(L10n.displayAlbum(album.title))
              .font(.title.bold())
              .lineLimit(2)

            Text(L10n.displayArtist(album.artist))
              .font(.title3.weight(.medium))
              .foregroundStyle(.secondary)
              .lineLimit(1)

            Text(metadata)
              .font(.subheadline)
              .foregroundStyle(.secondary)

            UnifiedPlayShuffleCapsuleRow(
              ids: album.trackIDs, queueName: queueName, alignment: .leading
            )
            .padding(.top, 4)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      } else {
        VStack(spacing: 10) {
          ArtworkView(artworkKey: album.artworkKey, size: 210, cornerRadius: 8)
          Text(L10n.displayAlbum(album.title))
            .font(.title2.weight(.bold))
            .multilineTextAlignment(.center)
          Text(L10n.displayArtist(album.artist))
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.secondary)
          Text(metadata)
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
      }
    }
    .padding(16)
    .padding(.vertical, 4)
  }
}

private struct AlbumNarrowTrackRowView: View {
  let trackNumber: Int
  let track: Track
  let rowInsets: EdgeInsets
  let isSelected: Bool
  let isSelecting: Bool
  let isAvailable: Bool
  let accentColor: Color
  let showDivider: Bool
  let dividerIndent: CGFloat
  let onSelect: () -> Void

  @State private var isHovered = false

  var body: some View {
    Button(action: onSelect) {
      HStack(spacing: 10) {
        if isSelecting {
          Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
            .font(.body)
            .foregroundStyle(isSelected ? accentColor : Color.secondary)
        }

        Text("\(trackNumber)")
          .font(.subheadline.monospacedDigit())
          .foregroundStyle(.secondary)
          .frame(width: 24, alignment: .trailing)

        TrackRow(
          track: track,
          isAvailable: isAvailable,
          showsArtwork: false,
          showsSubtitle: false
        )
      }
      .padding(rowInsets)
      .frame(maxWidth: .infinity, alignment: .leading)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(!isSelecting && !isAvailable)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background {
      if isHovered {
        Color.primary.opacity(0.045)
          .padding(.horizontal, -24)
      }
    }
    .overlay(alignment: .bottom) {
      if showDivider {
        AppDivider(preset: .row(leadingIndent: dividerIndent))
          .allowsHitTesting(false)
      }
    }
    .onHover { hovering in
      withAnimation(.easeOut(duration: 0.12)) {
        isHovered = hovering
      }
    }
    .onDisappear {
      isHovered = false
    }
    .contextMenu {
      if !isSelecting {
        TrackMenuItems(ids: [track.id], favouriteID: track.id, hideAlbumInGoTo: true)
      }
    }
  }
}

// MARK: - Artists (Pre-aggregated Summaries)

enum ArtistSortField: String, CaseIterable, Identifiable {
  case name = "Name"
  case albumCount = "Album Count"
  case songCount = "Song Count"

  var id: String { rawValue }

  @MainActor
  var localizedTitle: String {
    switch self {
    case .name: return L10n.tr("Name")
    case .albumCount: return L10n.tr("Albums")
    case .songCount: return L10n.tr("Songs")
    }
  }
}

enum SortDirection: String, CaseIterable {
  case ascending
  case descending
}

enum LibraryDisplayMode: String, CaseIterable {
  case rows
  case columns
}

private enum ArtistSorter {
  static func sort(
    _ items: [ArtistSummary],
    by field: ArtistSortField,
    direction: SortDirection
  ) -> [ArtistSummary] {
    let isDescending = direction == .descending

    let areInIncreasingOrder: (ArtistSummary, ArtistSummary) -> Bool = { lhs, rhs in
      switch field {
      case .name:
        let cmp = lhs.displayName.localizedStandardCompare(rhs.displayName)
        if cmp != .orderedSame {
          return isDescending ? (cmp == .orderedDescending) : (cmp == .orderedAscending)
        }
        let rawCmp = lhs.artist.localizedStandardCompare(rhs.artist)
        return isDescending ? (rawCmp == .orderedDescending) : (rawCmp == .orderedAscending)
      case .albumCount:
        if lhs.albumCount != rhs.albumCount {
          return isDescending ? (lhs.albumCount > rhs.albumCount) : (lhs.albumCount < rhs.albumCount)
        }
        if lhs.trackCount != rhs.trackCount {
          return isDescending ? (lhs.trackCount > rhs.trackCount) : (lhs.trackCount < rhs.trackCount)
        }
        return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
      case .songCount:
        if lhs.trackCount != rhs.trackCount {
          return isDescending ? (lhs.trackCount > rhs.trackCount) : (lhs.trackCount < rhs.trackCount)
        }
        if lhs.albumCount != rhs.albumCount {
          return isDescending ? (lhs.albumCount > rhs.albumCount) : (lhs.albumCount < rhs.albumCount)
        }
        return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
      }
    }
    return items.sorted(by: areInIncreasingOrder)
  }
}

private struct SortDropdownMenu<Option: Identifiable & Hashable>: View {
  let title: String
  let options: [Option]
  let optionTitle: (Option) -> String
  @Binding var selection: Option
  @Binding var direction: SortDirection
  var onChangeAnimation: Animation? = nil

  var body: some View {
    Menu {
      ForEach(options) { option in
        Toggle(
          optionTitle(option),
          isOn: Binding(
            get: { selection == option },
            set: { isOn in
              guard isOn else { return }
              withAnimation(onChangeAnimation) {
                selection = option
              }
            }
          )
        )
      }

      Divider()

      Toggle(
        L10n.tr("Descending"),
        isOn: Binding(
          get: { direction == .descending },
          set: { isOn in
            guard isOn else { return }
            withAnimation(onChangeAnimation) {
              direction = .descending
            }
          }
        )
      )

      Toggle(
        L10n.tr("Ascending"),
        isOn: Binding(
          get: { direction == .ascending },
          set: { isOn in
            guard isOn else { return }
            withAnimation(onChangeAnimation) {
              direction = .ascending
            }
          }
        )
      )
    } label: {
      HStack(spacing: 4) {
        Image(systemName: "arrow.up.arrow.down")
        Image(systemName: "chevron.down")
          .font(.caption2.weight(.semibold))
          .foregroundStyle(.secondary)
      }
    }
    .help(title)
    .accessibilityLabel(title)
  }
}

private struct DisplayModeToggleButton: View {
  @Binding var displayMode: LibraryDisplayMode
  var animation: Animation? = nil

  var body: some View {
    let isColumns = displayMode == .columns
    let label = L10n.tr(isColumns ? "Show as Rows" : "Show as Columns")
    Button {
      withAnimation(animation) {
        displayMode = isColumns ? .rows : .columns
      }
    } label: {
      Image(systemName: isColumns ? "square.grid.2x2" : "list.bullet")
    }
    .help(label)
    .accessibilityLabel(label)
  }
}

private struct ArtistSummary: Identifiable, Equatable {
  let id: String
  let artist: String
  let displayName: String
  let albumCount: Int
  let trackCount: Int
  let artworkKey: String?
  let subtitleText: String
  let trackIDs: [String]
}

struct ArtistsView: View {
  private static let rowInsets = EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16)
  private static let fullBleedRowInsets = EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0)

  @Environment(LibraryStore.self) private var library
  @Environment(\.themeManager) private var themeManager
  @Environment(\.appNavigation) private var navigation
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @AppStorage("artistLayoutMode") private var layoutMode: LibraryDisplayMode = .rows
  @AppStorage("artistSortField") private var sortField: ArtistSortField = .name
  @AppStorage("artistSortDirection") private var sortDirection: SortDirection = .ascending
  @State private var summaries: [ArtistSummary] = []
  @State private var lastIndexSignature: Int = 0
  @State private var availableWidth: CGFloat = 0

  @State private var searchQuery = ""
  @State private var isSearchPresented = false
  @State private var isSearchExpanded = false
  @State private var searchFocusToken = 0
  @State private var lastHandledCurrentPageSearchTrigger = 0

  @State private var dismissEventMonitor: Any?
  @State private var inlineSearchFieldRef = WeakSearchFieldBox()

  private var trimmedQuery: String {
    searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var isSearchingLocal: Bool {
    !trimmedQuery.isEmpty
  }

  private var isSearchActive: Bool {
    isSearchExpanded || isSearchingLocal
  }

  private var isAnySearchVisible: Bool {
    isSearchActive
  }

  private var searchPrompt: String {
    L10n.tr("Search")
  }

  private var searchFieldWidth: CGFloat {
    if availableWidth < 340 { return 76 }
    if availableWidth < 400 { return 96 }
    if availableWidth < 460 { return 116 }
    if availableWidth < 520 { return 136 }
    if availableWidth < 620 { return 150 }
    return 210
  }

  private var sortedSummaries: [ArtistSummary] {
    ArtistSorter.sort(summaries, by: sortField, direction: sortDirection)
  }

  private var filteredSummaries: [ArtistSummary] {
    let base = sortedSummaries
    guard isSearchingLocal else { return base }
    let q = trimmedQuery
    return base.filter { summary in
      summary.displayName.localizedCaseInsensitiveContains(q)
        || summary.artist.localizedCaseInsensitiveContains(q)
    }
  }

  private var usesFixedCardSize: Bool {
    StableCardGridLayout.usesFixedCardSize(
      availableWidth: availableWidth,
      compactMinimumWidth: StableCardGridLayout.artists.compactMinimumWidth
    )
  }

  private func currentIndexSignature() -> Int {
    var hasher = Hasher()
    hasher.combine(library.artists)
    hasher.combine(library.albums.count)
    hasher.combine(library.tracks.count)
    hasher.combine(library.artistSplitSettings.isEnabled)
    hasher.combine(library.artistSplitSettings.separatorsText)
    hasher.combine(library.artistSplitSettings.excludedArtistsText)
    return hasher.finalize()
  }

  private func buildSummaries() -> [ArtistSummary] {
    library.artists.map { artist in
      let artistAlbums = library.albums(byArtist: artist)
      let artistTracks = library.tracks(byArtist: artist)
      let artworkKey =
        artistAlbums.lazy.compactMap(\.artworkKey).first
        ?? artistTracks.lazy.compactMap(\.artworkKey).first
      let subtitle =
        "\(L10n.albumCount(artistAlbums.count)) · \(L10n.songCount(artistTracks.count))"
      return ArtistSummary(
        id: artist,
        artist: artist,
        displayName: L10n.displayArtist(artist),
        albumCount: artistAlbums.count,
        trackCount: artistTracks.count,
        artworkKey: artworkKey,
        subtitleText: subtitle,
        trackIDs: artistTracks.map(\.id)
      )
    }
  }

  private func refreshSummariesIfNeeded(force: Bool = false) {
    let sig = currentIndexSignature()
    if !force && sig == lastIndexSignature && !summaries.isEmpty {
      return
    }
    lastIndexSignature = sig
    let next = buildSummaries()
    if summaries != next {
      summaries = next
    }
  }

  @ViewBuilder
  private func toolbarButton(
    systemImage: String,
    title: String,
    action: @escaping () -> Void
  ) -> some View {
    let localized = L10n.tr(title)
    Button(action: action) {
      Image(systemName: systemImage)
    }
    .help(localized)
    .accessibilityLabel(localized)
  }

  @ViewBuilder
  private func inlineToolbarSearch(searchText: Binding<String>) -> some View {
    if isSearchActive {
      MacSearchFieldRepresentable(
        placeholder: searchPrompt,
        text: searchText,
        shouldFocus: isSearchExpanded,
        focusToken: searchFocusToken,
        fieldBox: inlineSearchFieldRef,
        onFocusChange: { focused in
          if focused {
            isSearchPresented = true
          } else if !isSearchingLocal {
            isSearchPresented = false
            isSearchExpanded = false
          }
        },
        onEscape: {
          collapseSearch()
        }
      )
      .padding(.leading, 4)
      .frame(minWidth: 64, idealWidth: searchFieldWidth, maxWidth: searchFieldWidth)
      .frame(width: searchFieldWidth, height: 24)
      .fixedSize(horizontal: false, vertical: true)
    } else {
      toolbarButton(
        systemImage: "magnifyingglass",
        title: "Search"
      ) {
        expandSearch()
      }
    }
  }

  private func syncAvailableWidth(_ newWidth: CGFloat) {
    guard newWidth.isFinite, newWidth > 0 else { return }
    if availableWidth == 0 {
      availableWidth = newWidth
      return
    }
    guard abs(newWidth - availableWidth) >= 1.5 else { return }

    let oldUsesFixed = StableCardGridLayout.usesFixedCardSize(
      availableWidth: availableWidth,
      compactMinimumWidth: StableCardGridLayout.artists.compactMinimumWidth
    )
    let newUsesFixed = StableCardGridLayout.usesFixedCardSize(
      availableWidth: newWidth,
      compactMinimumWidth: StableCardGridLayout.artists.compactMinimumWidth
    )
    let oldCols = StableCardGridLayout.artists.columns(
      forAvailableWidth: availableWidth,
      usesFixedSize: oldUsesFixed
    ).count
    let newCols = StableCardGridLayout.artists.columns(
      forAvailableWidth: newWidth,
      usesFixedSize: newUsesFixed
    ).count
    let shouldAnimate =
      oldCols != newCols
      && StableCardGridLayout.artists.shouldAnimateColumnReflow(
        previousAvailableWidth: availableWidth,
        newAvailableWidth: newWidth,
        usesFixedSize: newUsesFixed
      )

    var transaction = Transaction()
    transaction.animation =
      shouldAnimate ? TimbreMotion.gridReflow(reduceMotion: reduceMotion) : nil
    withTransaction(transaction) {
      availableWidth = newWidth
    }
  }

  private func expandSearch() {
    isSearchPresented = true
    searchFocusToken += 1
    isSearchExpanded = true
    installDismissMonitorIfNeeded()
  }

  private func dismissSearchFromOutside() {
    resignSearchFirstResponder()
    if !isSearchingLocal {
      isSearchPresented = false
      isSearchExpanded = false
    } else {
      isSearchExpanded = false
    }
  }

  private func collapseSearch() {
    resignSearchFirstResponder()
    searchQuery = ""
    isSearchPresented = false
    isSearchExpanded = false
  }

  private func resignSearchFirstResponder() {
    let activeField: NSView? = inlineSearchFieldRef.field
    if let window = activeField?.window {
      if window.firstResponder === activeField
        || window.firstResponder === (activeField as? NSTextField)?.currentEditor()
      {
        window.makeFirstResponder(nil)
      }
    } else if let keyWindow = NSApp.keyWindow,
      let responder = keyWindow.firstResponder as? NSTextView,
      responder.isFieldEditor
    {
      keyWindow.makeFirstResponder(nil)
    }
  }

  private func activeSearchViewForHitTest() -> NSView? {
    if isSearchActive {
      return inlineSearchFieldRef.field
    }
    return nil
  }

  @MainActor
  private func installDismissMonitorIfNeeded() {
    removeDismissMonitor()
    guard isAnySearchVisible else { return }

    dismissEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
      guard let targetView = activeSearchViewForHitTest(),
        let targetWindow = targetView.window,
        event.window === targetWindow
      else {
        dismissSearchFromOutside()
        return event
      }

      let pointInWindow = event.locationInWindow
      let insideField = targetView.bounds.contains(targetView.convert(pointInWindow, from: nil))

      var insideEditor = false
      if let textField = targetView as? NSTextField,
        let editor = textField.currentEditor() as? NSView
      {
        insideEditor = editor.bounds.contains(editor.convert(pointInWindow, from: nil))
      }

      if !insideField && !insideEditor {
        dismissSearchFromOutside()
      }
      return event
    }
  }

  @MainActor
  private func removeDismissMonitor() {
    if let monitor = dismissEventMonitor {
      NSEvent.removeMonitor(monitor)
      dismissEventMonitor = nil
    }
  }

  private func handleViewAppear() {
    refreshSummariesIfNeeded()
    if isSearchPresented || isSearchingLocal {
      isSearchExpanded = true
    }
    installDismissMonitorIfNeeded()
  }

  private func handleViewDisappear() {
    removeDismissMonitor()
    if !isSearchPresented && !isSearchingLocal {
      isSearchExpanded = false
    }
  }

  private func handleSearchStateChange() {
    if isSearchPresented {
      isSearchExpanded = true
    } else if !isSearchingLocal {
      isSearchExpanded = false
    }
    installDismissMonitorIfNeeded()
  }

  @ViewBuilder
  private var rowsContent: some View {
    let items = filteredSummaries
    List {
      if items.isEmpty {
        ContentUnavailableView.search(text: trimmedQuery)
          .padding(.top, 60)
          .listRowSeparator(.hidden)
      } else {
        ForEach(Array(items.enumerated()), id: \.element.id) { index, summary in
          ArtistListRow(
            summary: summary,
            rowInsets: Self.rowInsets,
            showDivider: index < items.count - 1,
            onSelectArtist: { selectedArtist in
              navigation.sidebarDetailPath.append(selectedArtist)
            }
          )
          .listRowSeparator(.hidden)
          .listRowInsets(Self.fullBleedRowInsets)
        }
      }
    }
    .listStyle(.plain)
    .hiddenScrollBackgroundIfThemed(themeManager)
    .safeAreaInset(edge: .bottom, spacing: 0) {
      Color.clear
        .frame(height: SidebarRootView.floatingPlayerBottomClearance)
        .allowsHitTesting(false)
    }
  }

  @ViewBuilder
  private var columnsContent: some View {
    let items = filteredSummaries
    ScrollView {
      VStack(spacing: 0) {
        if items.isEmpty {
          ContentUnavailableView.search(text: trimmedQuery)
            .padding(.top, 60)
        } else {
          ArtistGrid(
            summaries: items,
            availableWidth: availableWidth,
            centered: true,
            onSelectArtist: { selectedArtist in
              navigation.sidebarDetailPath.append(selectedArtist)
            }
          )
          .padding(.horizontal, 16)
          .padding(.top, 8)
        }
      }
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      Color.clear
        .frame(height: SidebarRootView.floatingPlayerBottomClearance)
        .allowsHitTesting(false)
    }
  }

  var body: some View {
    let searchTextBinding = Binding<String>(
      get: { searchQuery },
      set: { searchQuery = $0 }
    )

    Group {
      if summaries.isEmpty {
        VStack {
          ContentUnavailableView(
            L10n.tr("No Artists Yet"),
            systemImage: "music.mic",
            description: Text(L10n.tr("Artists appear once your library has songs."))
          )
          .padding(.top, 80)
          Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if layoutMode == .rows {
        rowsContent
      } else {
        columnsContent
      }
    }
    .onGeometryChange(for: CGFloat.self) { proxy in
      StableCardGridLayout.availableContentWidth(
        containerWidth: proxy.size.width,
        horizontalPadding: 16
      )
    } action: { newWidth in
      syncAvailableWidth(newWidth)
    }
    .onChange(of: library.artists) { _, _ in
      refreshSummariesIfNeeded()
    }
    .onChange(of: library.albums.count) { _, _ in
      refreshSummariesIfNeeded()
    }
    .onChange(of: library.tracks.count) { _, _ in
      refreshSummariesIfNeeded()
    }
    .navigationTitle(L10n.tr("Artists"))
    .modifier(AlbumsInlineNavTitleModifier())
    .toolbar {
      if !summaries.isEmpty {
        ToolbarItem(placement: .primaryAction) {
          DisplayModeToggleButton(
            displayMode: $layoutMode,
            animation: TimbreMotion.gridReflow(reduceMotion: reduceMotion)
          )
        }

        ToolbarItem(placement: .primaryAction) {
          SortDropdownMenu(
            title: L10n.tr("Sort"),
            options: ArtistSortField.allCases,
            optionTitle: { $0.localizedTitle },
            selection: $sortField,
            direction: $sortDirection,
            onChangeAnimation: TimbreMotion.gridReflow(reduceMotion: reduceMotion)
          )
        }
      }

      ToolbarItem(placement: .primaryAction) {
        inlineToolbarSearch(searchText: searchTextBinding)
      }
    }
    .modifier(
      SearchDismissLifecycleModifier(
        isSearchPresented: isSearchPresented,
        isSearchingLocal: isSearchingLocal,
        isAnySearchVisible: isAnySearchVisible,
        onAppearSync: handleViewAppear,
        onDisappearSync: handleViewDisappear,
        onMonitorStateChange: handleSearchStateChange
      )
    )
    .onAppear {
      lastHandledCurrentPageSearchTrigger = navigation.currentPageSearchFocusTrigger
    }
    .onChange(of: navigation.currentPageSearchFocusTrigger) { _, trigger in
      guard trigger != lastHandledCurrentPageSearchTrigger else { return }
      lastHandledCurrentPageSearchTrigger = trigger
      let isActiveArtistsPage =
        (navigation.sidebarSelection == .artists)
        || (navigation.selectedTab == .library && navigation.librarySection == .artists)
      guard isActiveArtistsPage,
        navigation.sidebarDetailPath.isEmpty,
        navigation.libraryPath.isEmpty
      else { return }
      expandSearch()
    }
    .overlay(alignment: .bottom) {
      if navigation.sidebarDetailPath.isEmpty && navigation.libraryPath.isEmpty {
        BottomFadeMask(height: 96)
          .allowsHitTesting(false)
      }
    }
  }
}

private struct ArtistGrid: View {
  let summaries: [ArtistSummary]
  var availableWidth: CGFloat? = nil
  var centered: Bool = false
  let onSelectArtist: (String) -> Void

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var measuredWidth: CGFloat = 0

  private var effectiveWidth: CGFloat {
    availableWidth ?? measuredWidth
  }

  private var usesFixedCardSize: Bool {
    StableCardGridLayout.usesFixedCardSize(
      availableWidth: effectiveWidth,
      compactMinimumWidth: StableCardGridLayout.artists.compactMinimumWidth
    )
  }

  var body: some View {
    let gridColumns = StableCardGridLayout.artists.columns(
      forAvailableWidth: effectiveWidth,
      usesFixedSize: usesFixedCardSize
    )
    let fixedCardWidth: CGFloat? =
      usesFixedCardSize
      ? StableCardGridLayout.artists.resolvedCardWidth(forAvailableWidth: effectiveWidth)
      : nil
    let fixedGridWidth: CGFloat? =
      usesFixedCardSize
      ? StableCardGridLayout.artists.resolvedGridWidth(forAvailableWidth: effectiveWidth)
      : nil

    LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 20) {
      ForEach(summaries) { summary in
        ArtistGridCard(
          summary: summary,
          cardWidth: fixedCardWidth,
          onSelectArtist: onSelectArtist
        )
      }
    }
    .frame(maxWidth: centered ? (fixedGridWidth ?? .infinity) : .infinity, alignment: .leading)
    .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
    .onGeometryChange(for: CGFloat.self) {
      $0.size.width
    } action: { newWidth in
      guard availableWidth == nil else { return }
      var transaction = Transaction()
      transaction.animation =
        StableCardGridLayout.artists.shouldAnimateColumnReflow(
          previousAvailableWidth: measuredWidth,
          newAvailableWidth: newWidth,
          usesFixedSize: usesFixedCardSize
        ) ? TimbreMotion.gridReflow(reduceMotion: reduceMotion) : nil
      withTransaction(transaction) {
        measuredWidth = newWidth
      }
    }
  }
}

private struct ArtistGridCard: View {
  let summary: ArtistSummary
  var cardWidth: CGFloat? = nil
  let onSelectArtist: (String) -> Void

  @State private var isHovered = false

  private var avatarSize: CGFloat {
    let base = cardWidth ?? 96
    return min(max(base * 0.62, 64), 104)
  }

  var body: some View {
    Button {
      onSelectArtist(summary.artist)
    } label: {
      VStack(spacing: 8) {
        ArtistAvatarView(
          artist: summary.artist,
          artworkKey: summary.artworkKey,
          size: avatarSize
        )
        VStack(spacing: 2) {
          Text(summary.displayName)
            .font(.subheadline.weight(.medium))
            .lineLimit(1)
          Text(summary.subtitleText)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
      }
      .frame(maxWidth: cardWidth ?? .infinity)
      .padding(.vertical, 10)
      .padding(.horizontal, 8)
      .background {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .fill(Color.primary.opacity(isHovered ? 0.05 : 0))
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .frame(maxWidth: cardWidth, alignment: .leading)
    .onHover { hovering in
      withAnimation(TimbreMotion.hoverState(reduceMotion: false)) {
        isHovered = hovering
      }
    }
    .onDisappear {
      isHovered = false
    }
    .contextMenu { TrackMenuItems(ids: summary.trackIDs) }
  }
}

private struct ArtistListRow: View {
  let summary: ArtistSummary
  let rowInsets: EdgeInsets
  let showDivider: Bool
  let onSelectArtist: (String) -> Void

  @State private var isHovered = false

  var body: some View {
    Button {
      onSelectArtist(summary.artist)
    } label: {
      HStack(spacing: 12) {
        ArtistAvatarView(artist: summary.artist, artworkKey: summary.artworkKey, size: 44)
        VStack(alignment: .leading, spacing: 2) {
          Text(summary.displayName)
            .font(.body.weight(.medium))
            .lineLimit(1)
          Text(summary.subtitleText)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        Spacer(minLength: 8)
      }
      .padding(rowInsets)
      .frame(maxWidth: .infinity, alignment: .leading)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background {
      if isHovered {
        Color.primary.opacity(0.045)
          .padding(.horizontal, -24)
      }
    }
    .overlay(alignment: .bottom) {
      if showDivider {
        AppDivider(preset: .row(leadingIndent: 72))
          .allowsHitTesting(false)
      }
    }
    .onHover { hovering in
      withAnimation(.easeOut(duration: 0.12)) {
        isHovered = hovering
      }
    }
    .onDisappear {
      isHovered = false
    }
    .contextMenu { TrackMenuItems(ids: summary.trackIDs) }
  }
}

// MARK: - Artist Detail (Cached Snapshot)

private struct ArtistDetailTrackItem: Identifiable, Equatable {
  let id: String
  let track: Track
  let subtitle: String
}

private struct ArtistDetailSnapshot: Equatable {
  let albums: [LibraryStore.Album]
  let trackItems: [ArtistDetailTrackItem]
  let resolvedAlbumByTrackID: [String: LibraryStore.Album]
  let trackIDs: [String]
  let totalDuration: TimeInterval
  let artworkKey: String?
  let metadataText: String
  let queueName: String

  static func empty(for artist: String) -> ArtistDetailSnapshot {
    ArtistDetailSnapshot(
      albums: [],
      trackItems: [],
      resolvedAlbumByTrackID: [:],
      trackIDs: [],
      totalDuration: 0,
      artworkKey: nil,
      metadataText: "\(L10n.albumCount(0)) · \(L10n.songCount(0)) · \(formatTime(0))",
      queueName: "Artist: \(artist)"
    )
  }
}

private enum ArtistDetailTab: String, CaseIterable {
  case songs
  case albums

  var title: String {
    switch self {
    case .songs: return L10n.tr("Songs")
    case .albums: return L10n.tr("Albums")
    }
  }
}

private enum ArtistSongSortField: String, CaseIterable, Identifiable {
  case title = "Title"
  case album = "Album"

  var id: String { rawValue }

  @MainActor
  var localizedTitle: String { L10n.tr(rawValue) }
}

private struct ArtistDetailTabBar: View {
  @Binding var selection: ArtistDetailTab
  let accentColor: Color
  let hasAlbums: Bool

  var body: some View {
    HStack(spacing: 24) {
      ForEach(ArtistDetailTab.allCases, id: \.self) { tab in
        if tab == .albums && !hasAlbums {
          EmptyView()
        } else {
          let isSelected = selection == tab
          Button {
            selection = tab
          } label: {
            VStack(spacing: 6) {
              Text(tab.title)
                .font(.headline.weight(isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? .primary : .secondary)
              Capsule()
                .fill(isSelected ? accentColor : Color.clear)
                .frame(height: 2.5)
            }
            .fixedSize(horizontal: true, vertical: false)
          }
          .buttonStyle(.plain)
        }
      }
      Spacer(minLength: 0)
    }
  }
}

struct ArtistDetailView: View {
  private static let rowInsets = EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16)
  private static let fullBleedRowInsets = EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0)

  let artist: String
  @Environment(LibraryStore.self) private var library
  @Environment(PlayerController.self) private var player
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.themeManager) private var themeManager
  @AppStorage("artistDetailAlbumSortDescending") private var sortAlbumsDescending: Bool = true
  @AppStorage("artistDetailSongSortField") private var songSortField: ArtistSongSortField = .title
  @AppStorage("artistDetailSongSortDirection") private var songSortDirection: SortDirection = .ascending
  @State private var availableWidth: CGFloat = 0
  @State private var topSafeAreaInset: CGFloat = 0
  @State private var scrollOffset: CGFloat = 0
  @State private var cursorSyncToken: Int = 0
  @State private var selectedAlbum: LibraryStore.Album?
  @State private var snapshot: ArtistDetailSnapshot?
  @State private var selectedTab: ArtistDetailTab = .songs
  @State private var tabScrollOffsets: [ArtistDetailTab: CGFloat] = [:]
  @State private var lockedStickyWhenSwitchingTab: Bool = false
  @State private var tabSwitchCollapseOffset: CGFloat? = nil
  @State private var isRestoringTabScroll: Bool = false
  @State private var maxScrollableOffset: CGFloat = .greatestFiniteMagnitude

  private var usesFixedCardSize: Bool {
    StableCardGridLayout.usesFixedCardSize(
      availableWidth: availableWidth,
      compactMinimumWidth: StableCardGridLayout.albums.compactMinimumWidth
    )
  }

  private var usesWideHero: Bool {
    AppLayout.usesWideDetailHero(forWidth: availableWidth)
  }

  private func sortedArtistAlbums(from albums: [LibraryStore.Album]) -> [LibraryStore.Album] {
    albums.sorted { lhs, rhs in
      let y0 = (lhs.year ?? 0) > 0 ? (lhs.year ?? 0) : Int.min
      let y1 = (rhs.year ?? 0) > 0 ? (rhs.year ?? 0) : Int.min
      if y0 != y1 {
        return sortAlbumsDescending ? (y0 > y1) : (y0 < y1)
      }
      return L10n.displayAlbum(lhs.title).localizedStandardCompare(L10n.displayAlbum(rhs.title))
        == .orderedAscending
    }
  }

  private func sortedArtistTracks(from tracks: [Track]) -> [Track] {
    let isDescending = songSortDirection == .descending
    return tracks.sorted { lhs, rhs in
      let cmp: ComparisonResult
      switch songSortField {
      case .title:
        cmp = lhs.title.localizedStandardCompare(rhs.title)
        if cmp == .orderedSame {
          let albumCmp = L10n.displayAlbum(lhs.album).localizedStandardCompare(
            L10n.displayAlbum(rhs.album)
          )
          if albumCmp != .orderedSame {
            return isDescending ? (albumCmp == .orderedDescending) : (albumCmp == .orderedAscending)
          }
          return (lhs.trackNumber ?? Int.max) < (rhs.trackNumber ?? Int.max)
        }
      case .album:
        cmp = L10n.displayAlbum(lhs.album).localizedStandardCompare(
          L10n.displayAlbum(rhs.album)
        )
        if cmp == .orderedSame {
          let t0 = lhs.trackNumber ?? Int.max
          let t1 = rhs.trackNumber ?? Int.max
          if t0 != t1 { return t0 < t1 }
          return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
      }
      return isDescending ? (cmp == .orderedDescending) : (cmp == .orderedAscending)
    }
  }

  private func buildSnapshot() -> ArtistDetailSnapshot {
    let tracks = sortedArtistTracks(from: library.tracks(byArtist: artist))
    let albums = sortedArtistAlbums(from: library.albums(byArtist: artist))
    let trackIDs = tracks.map(\.id)
    let totalDuration = tracks.reduce(0) { $0 + $1.duration }
    let artworkKey =
      albums.lazy.compactMap(\.artworkKey).first
      ?? tracks.lazy.compactMap(\.artworkKey).first
    let metadata =
      "\(L10n.albumCount(albums.count)) · \(L10n.songCount(tracks.count)) · \(formatTime(totalDuration))"
    var albumMap: [String: LibraryStore.Album] = [:]
    albumMap.reserveCapacity(tracks.count)
    let trackItems = tracks.map { track in
      if let album = resolvedAlbum(for: track) {
        albumMap[track.id] = album
      }
      return ArtistDetailTrackItem(
        id: track.id,
        track: track,
        subtitle: L10n.displayAlbum(track.album)
      )
    }
    return ArtistDetailSnapshot(
      albums: albums,
      trackItems: trackItems,
      resolvedAlbumByTrackID: albumMap,
      trackIDs: trackIDs,
      totalDuration: totalDuration,
      artworkKey: artworkKey,
      metadataText: metadata,
      queueName: "Artist: \(artist)"
    )
  }

  private func resolvedAlbum(for track: Track) -> LibraryStore.Album? {
    if let exact = library.albums.first(where: {
      $0.title == track.album && ($0.artist == track.albumArtist || $0.artist == track.artist)
    }) {
      return exact
    }
    if let containing = library.albums.first(where: {
      $0.title == track.album && $0.trackIDs.contains(track.id)
    }) {
      return containing
    }
    return library.albums.first(where: { $0.title == track.album })
  }

  private func refreshSnapshotIfNeeded() {
    let next = buildSnapshot()
    if snapshot != next {
      snapshot = next
    }
  }

  private var albumSortMenu: some View {
    let title = L10n.tr("Sort Albums by Year")
    return Menu {
      Toggle(
        L10n.tr("Descending"),
        isOn: Binding(
          get: { sortAlbumsDescending },
          set: { isOn in
            if isOn {
              sortAlbumsDescending = true
            }
          }
        )
      )

      Toggle(
        L10n.tr("Ascending"),
        isOn: Binding(
          get: { !sortAlbumsDescending },
          set: { isOn in
            if isOn {
              sortAlbumsDescending = false
            }
          }
        )
      )
    } label: {
      Image(systemName: "arrow.up.arrow.down")
    }
    .help(title)
    .accessibilityLabel(title)
  }

  private var songSortMenu: some View {
    let title = L10n.tr("Sort Songs")
    return Menu {
      ForEach(ArtistSongSortField.allCases) { field in
        Toggle(
          field.localizedTitle,
          isOn: Binding(
            get: { songSortField == field },
            set: { isOn in
              if isOn {
                songSortField = field
              }
            }
          )
        )
      }

      Divider()

      Toggle(
        L10n.tr("Ascending"),
        isOn: Binding(
          get: { songSortDirection == .ascending },
          set: { isOn in
            if isOn {
              songSortDirection = .ascending
            }
          }
        )
      )

      Toggle(
        L10n.tr("Descending"),
        isOn: Binding(
          get: { songSortDirection == .descending },
          set: { isOn in
            if isOn {
              songSortDirection = .descending
            }
          }
        )
      )
    } label: {
      Image(systemName: "arrow.up.arrow.down")
    }
    .help(title)
    .accessibilityLabel(title)
  }

  var body: some View {
    let currentSnapshot = snapshot ?? ArtistDetailSnapshot.empty(for: artist)
    let stickyThreshold: CGFloat = usesWideHero ? 95 : 165
    let stickyHeaderHeight: CGFloat = 84
    let hasFullStickySpace = maxScrollableOffset > (stickyThreshold + stickyHeaderHeight)
    let canStaySticky = hasFullStickySpace
    let isTabLockedSticky = lockedStickyWhenSwitchingTab && canStaySticky
    let effectiveCollapseOffset: CGFloat =
      isTabLockedSticky
      ? max(scrollOffset, tabSwitchCollapseOffset ?? (stickyThreshold + 130))
      : scrollOffset
    let artistCollapse = DetailHeaderCollapse.progress(scrollOffset: effectiveCollapseOffset)
    let showArtistStickyHeader = (scrollOffset > (stickyThreshold + 12) && canStaySticky) || isTabLockedSticky
    let backdropHeight = HeroHeaderBackdropLayout.backdropHeight(
      for: .artist,
      usesWideHero: usesWideHero,
      topSafeAreaInset: topSafeAreaInset
    )

    ZStack(alignment: .top) {
      HeroHeaderBackdrop(
        artworkKey: currentSnapshot.artworkKey,
        fallbackColor: themeManager.accentColor,
        height: backdropHeight
      )
      .opacity(
        HeroHeaderBackdropLayout.scrollOpacity(
          scrollOffset: scrollOffset, backdropHeight: backdropHeight)
      )
      .offset(
        y: HeroHeaderBackdropLayout.scrollVerticalOffset(
          scrollOffset: scrollOffset,
          backdropHeight: backdropHeight,
          reduceMotion: reduceMotion
        )
      )
      .ignoresSafeArea(.container, edges: .top)

      ScrollViewReader { scrollProxy in
        List {
          Color.clear
            .frame(height: 0)
            .id("artist-detail-top-anchor")
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)

          heroHeader(
            artworkKey: currentSnapshot.artworkKey,
            metadataText: currentSnapshot.metadataText,
            trackIDs: currentSnapshot.trackIDs,
            queueName: currentSnapshot.queueName
          )
          .opacity(showArtistStickyHeader ? 0 : Double(max(0, min(1, 1 - artistCollapse * 1.35))))
          .listRowSeparator(.hidden)
          .listRowInsets(EdgeInsets())
          .listRowBackground(Color.clear)

          if !usesWideHero {
            UnifiedPlayShuffleCapsuleRow(
              ids: currentSnapshot.trackIDs,
              queueName: currentSnapshot.queueName,
              alignment: .center
            )
            .opacity(showArtistStickyHeader ? 0 : 1)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.horizontal, Self.rowInsets.leading)
            .padding(.top, 2)
            .padding(.bottom, 12)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
          }

          ArtistDetailTabBar(
            selection: $selectedTab,
            accentColor: themeManager.accentColor,
            hasAlbums: !currentSnapshot.albums.isEmpty
          )
          .id("artist-detail-tab-anchor")
          .padding(.horizontal, Self.rowInsets.leading)
          .padding(.top, 4)
          .padding(.bottom, 8)
          .listRowSeparator(.hidden)
          .listRowInsets(EdgeInsets())
          .listRowBackground(Color.clear)

          if selectedTab == .albums && !currentSnapshot.albums.isEmpty {
            AlbumGrid(
              albums: currentSnapshot.albums,
              availableWidth: availableWidth,
              centered: false,
              onSelectAlbum: { album in
                selectedAlbum = album
              }
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            .listRowSeparator(.hidden)
            .listRowInsets(
              EdgeInsets(
                top: 4, leading: Self.rowInsets.leading, bottom: 16,
                trailing: Self.rowInsets.trailing)
            )
            .listRowBackground(Color.clear)
          } else {
            ArtistDetailTracksListContent(
              trackItems: currentSnapshot.trackItems,
              resolvedAlbumByTrackID: currentSnapshot.resolvedAlbumByTrackID,
              trackIDs: currentSnapshot.trackIDs,
              queueName: currentSnapshot.queueName,
              rowInsets: Self.rowInsets,
              fullBleedRowInsets: Self.fullBleedRowInsets,
              cursorSyncToken: cursorSyncToken,
              onSelectAlbum: { album in
                selectedAlbum = album
              }
            )
          }
        }
        .onChange(of: selectedTab) { previousTab, nextTab in
          tabScrollOffsets[previousTab] = scrollOffset
          let stickyHeaderHeight: CGFloat = 84
          let hasScrollSpaceForTarget = maxScrollableOffset > (stickyThreshold + stickyHeaderHeight)
          let wasSticky = (scrollOffset > (stickyThreshold + 12) || lockedStickyWhenSwitchingTab) && hasScrollSpaceForTarget

          if wasSticky {
            lockedStickyWhenSwitchingTab = true
            tabSwitchCollapseOffset = max(
              scrollOffset,
              tabSwitchCollapseOffset ?? (stickyThreshold + 130)
            )
          } else {
            lockedStickyWhenSwitchingTab = false
            tabSwitchCollapseOffset = nil
          }

          isRestoringTabScroll = true
          DispatchQueue.main.async {
            if wasSticky {
              scrollProxy.scrollTo("artist-detail-tab-anchor", anchor: .top)
            } else {
              scrollProxy.scrollTo("artist-detail-top-anchor", anchor: .top)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
              isRestoringTabScroll = false
            }
          }
        }
      }
      .onGeometryChange(for: CGFloat.self) { proxy in
        StableCardGridLayout.availableContentWidth(
          containerWidth: proxy.size.width,
          horizontalPadding: Self.rowInsets.leading
        )
      } action: { newWidth in
        var transaction = Transaction()
        transaction.animation =
          StableCardGridLayout.albums.shouldAnimateColumnReflow(
            previousAvailableWidth: availableWidth,
            newAvailableWidth: newWidth,
            usesFixedSize: usesFixedCardSize
          ) ? TimbreMotion.gridReflow(reduceMotion: reduceMotion) : nil
        withTransaction(transaction) {
          availableWidth = newWidth
        }
      }
      .modifier(DetailScrollOffsetModifier(scrollOffset: $scrollOffset))
      .onScrollGeometryChange(for: CGFloat.self) { geo in
        max(
          0,
          geo.contentSize.height - geo.containerSize.height
            + geo.contentInsets.top + geo.contentInsets.bottom
        )
      } action: { _, maxOffset in
        let rounded = (maxOffset * 2).rounded() / 2
        if maxScrollableOffset != rounded {
          maxScrollableOffset = rounded
          if !isRestoringTabScroll && rounded <= (stickyThreshold + stickyHeaderHeight) {
            lockedStickyWhenSwitchingTab = false
            tabSwitchCollapseOffset = nil
          }
        }
      }
      .listStyle(.plain)
      .hiddenScrollBackgroundIfThemed(themeManager)
      .scrollContentBackground(.hidden)

      StickyDetailHeader(
        title: L10n.displayArtist(artist),
        subtitle: currentSnapshot.metadataText,
        artworkKey: currentSnapshot.artworkKey,
        isArtistAvatar: true,
        artistNameForAvatar: artist,
        trackIDs: currentSnapshot.trackIDs,
        queueName: currentSnapshot.queueName,
        progress: artistCollapse,
        showsTitle: false,
        showsPlaybackControls: true,
        compactIconOnlyControls: true
      ) {
        ArtistDetailTabBar(
          selection: $selectedTab,
          accentColor: themeManager.accentColor,
          hasAlbums: !currentSnapshot.albums.isEmpty
        )
        .padding(.horizontal, Self.rowInsets.leading)
        .padding(.bottom, 6)
      }
      .transaction { tx in
        if isTabLockedSticky {
          tx.animation = nil
        }
      }
      .opacity(showArtistStickyHeader ? 1 : 0)
      .offset(y: showArtistStickyHeader ? 0 : -12)
      .allowsHitTesting(showArtistStickyHeader)
      .animation(isTabLockedSticky ? nil : .snappy(duration: 0.2), value: showArtistStickyHeader)
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      Color.clear
        .frame(height: SidebarRootView.floatingPlayerBottomClearance)
        .allowsHitTesting(false)
    }
    .onAppear {
      refreshSnapshotIfNeeded()
    }
    .onChange(of: artist) { _, _ in
      snapshot = nil
      tabScrollOffsets.removeAll()
      lockedStickyWhenSwitchingTab = false
      tabSwitchCollapseOffset = nil
      isRestoringTabScroll = false
      maxScrollableOffset = .greatestFiniteMagnitude
      refreshSnapshotIfNeeded()
    }
    .onChange(of: scrollOffset) { oldOffset, newOffset in
      guard !isRestoringTabScroll else { return }
      tabScrollOffsets[selectedTab] = newOffset
      let stickyHeaderHeight: CGFloat = 84
      if (newOffset <= max(4, stickyThreshold - 20) && oldOffset > newOffset)
        || maxScrollableOffset <= (stickyThreshold + stickyHeaderHeight)
      {
        lockedStickyWhenSwitchingTab = false
        tabSwitchCollapseOffset = nil
      }
    }
    .onChange(of: sortAlbumsDescending) { _, _ in
      refreshSnapshotIfNeeded()
    }
    .onChange(of: songSortField) { _, _ in
      refreshSnapshotIfNeeded()
    }
    .onChange(of: songSortDirection) { _, _ in
      refreshSnapshotIfNeeded()
    }
    .onChange(of: library.albums) { _, _ in
      refreshSnapshotIfNeeded()
    }
    .onChange(of: library.tracks) { _, _ in
      refreshSnapshotIfNeeded()
    }
    .onGeometryChange(for: CGFloat.self) {
      $0.safeAreaInsets.top
    } action: {
      topSafeAreaInset = $0
    }
    .navigationTitle(L10n.displayArtist(artist))
    .modifier(AlbumsInlineNavTitleModifier())
    .toolbar {
      ToolbarItemGroup(placement: .automatic) {

        if selectedTab == .albums {
          if !currentSnapshot.albums.isEmpty {
            albumSortMenu
          }
        } else if !currentSnapshot.trackItems.isEmpty {
          songSortMenu
        }
        Menu(L10n.tr("More"), systemImage: "ellipsis.circle") {
          TrackMenuItems(ids: currentSnapshot.trackIDs)
        }
      }
    }
    .navigationDestination(item: $selectedAlbum) { album in
      AlbumDetailView(album: album)
    }
    .preference(key: DetailViewActivePreferenceKey.self, value: true)
    .overlay(alignment: .bottom) {
      BottomFadeMask(height: 128)
        .allowsHitTesting(false)
    }
  }

  @ViewBuilder
  private func heroHeader(
    artworkKey: String?,
    metadataText: String,
    trackIDs: [String],
    queueName: String
  ) -> some View {
    Group {
      if usesWideHero {
        HStack(alignment: .center, spacing: 22) {
          ArtistAvatarView(artist: artist, artworkKey: artworkKey, size: 136)

          VStack(alignment: .leading, spacing: 6) {
            Text(L10n.displayArtist(artist))
              .font(.title.bold())
              .lineLimit(2)

            Text(metadataText)
              .font(.subheadline)
              .foregroundStyle(.secondary)

            UnifiedPlayShuffleCapsuleRow(ids: trackIDs, queueName: queueName, alignment: .leading)
              .padding(.top, 6)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      } else {
        VStack(spacing: 10) {
          ArtistAvatarView(artist: artist, artworkKey: artworkKey, size: 120)
          Text(L10n.displayArtist(artist))
            .font(.title2.weight(.bold))
            .multilineTextAlignment(.center)
          Text(metadataText)
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
      }
    }
    .padding(.horizontal, Self.rowInsets.leading)
    .padding(.top, 12)
    .padding(.bottom, 16)
  }
}

private struct ArtistDetailTracksListContent: View, Equatable {
  let trackItems: [ArtistDetailTrackItem]
  let resolvedAlbumByTrackID: [String: LibraryStore.Album]
  let trackIDs: [String]
  let queueName: String
  let rowInsets: EdgeInsets
  let fullBleedRowInsets: EdgeInsets
  let cursorSyncToken: Int
  let onSelectAlbum: (LibraryStore.Album) -> Void

  @Environment(LibraryStore.self) private var library
  @Environment(PlayerController.self) private var player

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.trackItems == rhs.trackItems
      && lhs.resolvedAlbumByTrackID == rhs.resolvedAlbumByTrackID
      && lhs.trackIDs == rhs.trackIDs
      && lhs.queueName == rhs.queueName
      && lhs.rowInsets == rhs.rowInsets
      && lhs.fullBleedRowInsets == rhs.fullBleedRowInsets
      && lhs.cursorSyncToken == rhs.cursorSyncToken
  }

  var body: some View {
    ForEach(Array(trackItems.enumerated()), id: \.element.id) { index, item in
      let resolved = resolvedAlbumByTrackID[item.id]
      ArtistDetailTrackRowView(
        track: item.track,
        subtitle: item.subtitle,
        rowInsets: rowInsets,
        isAvailable: library.isAvailable(item.track),
        showDivider: index < trackItems.count - 1,
        cursorSyncToken: cursorSyncToken,
        onAlbumTap: resolved.map { album in
          { onSelectAlbum(album) }
        },
        onSelect: {
          player.playInNamedQueue(
            trackIDs,
            name: queueName,
            startAt: index
          )
        }
      )
      .id("artist-track-\(item.id)")
      .listRowSeparator(.hidden)
      .listRowInsets(fullBleedRowInsets)
      .listRowBackground(Color.clear)
    }
  }
}

private struct ArtistDetailTrackRowView: View {
  let track: Track
  let subtitle: String
  let rowInsets: EdgeInsets
  let isAvailable: Bool
  let showDivider: Bool
  var cursorSyncToken: Int = 0
  var onAlbumTap: (() -> Void)? = nil
  let onSelect: () -> Void

  @Environment(PlayerController.self) private var player
  @Environment(\.themeManager) private var themeManager
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isHovered = false
  @State private var isArtworkHovered = false

  private var formattedDuration: String {
    let totalSeconds = max(0, Int(track.duration.rounded()))
    let minutes = totalSeconds / 60
    let seconds = totalSeconds % 60
    return String(format: "%d:%02d", minutes, seconds)
  }

  var body: some View {
    let isCurrent = player.currentTrack?.id == track.id
    let showPlayingAnimation = isCurrent && player.isPlaying
    let activeTint = themeManager.accentColor
    let shape = RoundedRectangle(cornerRadius: 4.4, style: .continuous)

    let artworkContent = ArtworkView(artworkKey: track.artworkKey, size: 44)
      .frame(width: 44, height: 44)
      .opacity(isAvailable ? 1.0 : 0.45)
      .overlay {
        if isAvailable && isArtworkHovered {
          ZStack {
            Color.black.opacity(0.45)
            Image(systemName: showPlayingAnimation ? "pause.fill" : "play.fill")
              .font(.system(size: 15, weight: .semibold))
              .foregroundStyle(.white)
          }
          .clipShape(shape)
        }
      }
      .clipShape(shape)
      .contentShape(shape)

    HStack(spacing: 12) {
      Group {
        if isAvailable {
          Button {
            if isCurrent {
              player.togglePlayPause()
            } else {
              onSelect()
            }
          } label: {
            artworkContent
          }
          .buttonStyle(.plain)
          .help(showPlayingAnimation ? L10n.tr("Pause") : L10n.tr("Play"))
          .accessibilityLabel(showPlayingAnimation ? L10n.tr("Pause") : L10n.tr("Play"))
        } else {
          artworkContent
        }
      }
      .frame(width: 44, height: 44)
      .onHover { hovering in
        guard isAvailable else {
          isArtworkHovered = false
          return
        }
        withAnimation(.easeOut(duration: 0.12)) {
          isArtworkHovered = hovering
        }
      }
      .onDisappear {
        isArtworkHovered = false
      }

      VStack(alignment: .leading, spacing: 2) {
        Text(track.title)
          .foregroundStyle(isCurrent ? activeTint : .primary)
          .lineLimit(1)

        if let onAlbumTap, !track.album.isEmpty {
          AlbumHoverLinkButton(
            label: subtitle,
            font: .subheadline,
            baseColor: Color(nsColor: .secondaryLabelColor),
            hoverColor: .primary,
            lineLimit: 1,
            syncToken: cursorSyncToken,
            action: onAlbumTap
          )
          .buttonStyle(.borderless)
        } else {
          Text(subtitle)
            .font(.subheadline)
            .foregroundStyle(Color(nsColor: .secondaryLabelColor))
            .lineLimit(1)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      HStack(spacing: 8) {
        if isCurrent {
          let indicator = Image(systemName: showPlayingAnimation ? "waveform" : "pause.fill")
            .foregroundStyle(activeTint)
          if #available(macOS 14.0, *) {
            indicator.symbolEffect(
              .variableColor.iterative, isActive: showPlayingAnimation && !reduceMotion)
          } else {
            indicator
          }
        }
        Text(formattedDuration)
          .font(.body.monospacedDigit())
          .foregroundStyle(isCurrent ? activeTint : .secondary)
          .lineLimit(1)
      }
    }
    .padding(rowInsets)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background {
      if isHovered {
        Color.primary.opacity(0.045)
          .padding(.horizontal, -24)
      }
    }
    .overlay(alignment: .bottom) {
      if showDivider {
        AppDivider(preset: .row(leadingIndent: 72))
          .allowsHitTesting(false)
      }
    }
    .onHover { hovering in
      withAnimation(.easeOut(duration: 0.12)) {
        isHovered = hovering
      }
    }
    .onDisappear {
      isHovered = false
    }
    .contextMenu {
      TrackMenuItems(ids: [track.id], favouriteID: track.id, hideArtistInGoTo: true)
    }
  }
}
private struct BottomFadeMask: View {
  var height: CGFloat = 96

  var body: some View {
    LinearGradient(
      stops: [
        .init(color: .clear, location: 0.0),
        .init(color: Color(nsColor: .windowBackgroundColor).opacity(0.45), location: 0.55),
        .init(color: Color(nsColor: .windowBackgroundColor).opacity(0.88), location: 1.0),
      ],
      startPoint: .top,
      endPoint: .bottom
    )
    .frame(height: height)
    .frame(maxWidth: .infinity, alignment: .bottom)
    .ignoresSafeArea(.all, edges: .bottom)
  }
}

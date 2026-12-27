import AppKit
import SwiftUI

enum SongSort: String, CaseIterable, Identifiable {
  case title = "Title"
  case artist = "Artist"
  case album = "Album"
  case playCount = "Play Count"
  case dateAdded = "Recently Added"
  case dateModified = "Date Modified"

  var id: String { rawValue }

  @MainActor
  var localizedTitle: String { L10n.tr(rawValue) }
}

enum SongSortDirection: String, CaseIterable {
  case ascending
  case descending
}

private struct SongListSnapshot: Equatable {
  let tracks: [Track]
  let trackIDs: [String]
}

private struct BatchDeleteRequest: Identifiable {
  let id = UUID()
  let tracks: [Track]
}

struct SongsView: View {
  private static let rowInsets = EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16)
  private static let fullBleedRowInsets = EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0)

  @Environment(LibraryStore.self) private var library
  @Environment(PlayerController.self) private var player
  @Environment(PlayHistoryStore.self) private var playHistory
  @Environment(NewPlaylistPrompt.self) private var newPlaylist
  @Environment(\.appNavigation) private var navigation
  @Environment(\.lyricsStore) private var lyricsStore
  @Environment(\.languageManager) private var languageManager
  @Environment(\.themeManager) private var themeManager
  @Environment(\.toastManager) private var toastManager
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @AppStorage("songSort") private var sort: SongSort = .title
  @AppStorage("songSortDirection") private var sortDirection: SongSortDirection = .ascending

  @State private var isSelecting = false
  @State private var selectedTrackIDs: Set<String> = []
  @State private var batchDeleteRequest: BatchDeleteRequest?
  @State private var batchDeleteError: String?

  @State private var isScrolling = false
  @State private var lastScrollOffset: CGFloat?
  @State private var cursorSyncToken = 0
  @State private var locateButtonGraceTask: Task<Void, Never>?
  @State private var locateFollowUpTask: Task<Void, Never>?

  @State private var isSearchExpanded = false
  @State private var searchFocusToken = 0
  @State private var lastHandledSearchFocusTrigger = 0
  @State private var availableWidth: CGFloat = 800

  @State private var dismissEventMonitor: Any?
  @State private var inlineSearchFieldRef: WeakSearchFieldBox = WeakSearchFieldBox()

  @State private var listSnapshot = SongListSnapshot(tracks: [], trackIDs: [])

  private var trimmedQuery: String {
    navigation.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var isSearchingLocal: Bool {
    !trimmedQuery.isEmpty
  }

  private var isAnySearchVisible: Bool {
    isSearchActive
  }

  private func computeSongs() -> [Track] {
    if isSearchingLocal {
      return library.search(trimmedQuery, field: navigation.searchField)
    }
    func ascending(_ a: String, _ b: String) -> Bool {
      a.localizedStandardCompare(b) == .orderedAscending
    }
    let isDescending = sortDirection == .descending

    switch sort {
    case .title:
      return library.tracks.sorted {
        let cmp = $0.title.localizedStandardCompare($1.title)
        if cmp == .orderedSame {
          return $0.id < $1.id
        }
        return isDescending ? (cmp == .orderedDescending) : (cmp == .orderedAscending)
      }
    case .playCount:
      return library.tracks.sorted { lhs, rhs in
        let c1 = playHistory.count(for: lhs.id)
        let c2 = playHistory.count(for: rhs.id)
        if c1 != c2 {
          return isDescending ? (c1 > c2) : (c1 < c2)
        }
        return ascending(lhs.title, rhs.title)
      }
    case .artist:
      return library.tracks.sorted { lhs, rhs in
        if lhs.artist != rhs.artist {
          let cmp = lhs.artist.localizedStandardCompare(rhs.artist)
          return isDescending ? (cmp == .orderedDescending) : (cmp == .orderedAscending)
        }
        return ascending(lhs.title, rhs.title)
      }
    case .album:
      return library.tracks.sorted { lhs, rhs in
        if lhs.album != rhs.album {
          let cmp = lhs.album.localizedStandardCompare(rhs.album)
          return isDescending ? (cmp == .orderedDescending) : (cmp == .orderedAscending)
        }
        return ascending(lhs.title, rhs.title)
      }
    case .dateAdded:
      return library.tracks.sorted { lhs, rhs in
        if lhs.dateAdded != rhs.dateAdded {
          return isDescending ? (lhs.dateAdded > rhs.dateAdded) : (lhs.dateAdded < rhs.dateAdded)
        }
        return ascending(lhs.title, rhs.title)
      }
    case .dateModified:
      return library.tracks.sorted { lhs, rhs in
        if lhs.modified != rhs.modified {
          return isDescending ? (lhs.modified > rhs.modified) : (lhs.modified < rhs.modified)
        }
        return ascending(lhs.title, rhs.title)
      }
    }
  }

  private func refreshListSnapshot() {
    let computed = computeSongs()
    let next = SongListSnapshot(tracks: computed, trackIDs: computed.map(\.id))
    if listSnapshot != next {
      listSnapshot = next
    }
  }

  private var currentTrackInListID: String? {
    guard let currentID = player.currentTrack?.id,
      listSnapshot.trackIDs.contains(currentID)
    else {
      return nil
    }
    return currentID
  }

  private var canShowLocateButton: Bool {
    currentTrackInListID != nil && isScrolling
  }

  private var searchPrompt: String {
    L10n.tr("Search")
  }

  private var isSearchActive: Bool {
    isSearchExpanded || isSearchingLocal
  }

  private var searchFieldWidth: CGFloat {
    if availableWidth < 340 { return 76 }
    if availableWidth < 400 { return 96 }
    if availableWidth < 460 { return 116 }
    if availableWidth < 520 { return 136 }
    if availableWidth < 620 { return 150 }
    return 210
  }

  var body: some View {
    let searchTextBinding = Binding<String>(
      get: { navigation.searchQuery },
      set: { navigation.updateSearchQueryFromUser($0) }
    )
    let ids = listSnapshot.trackIDs
    let selectableIDs = ids
    let allSelected =
      !selectableIDs.isEmpty && selectableIDs.allSatisfy { selectedTrackIDs.contains($0) }

    Group {
      if library.tracks.isEmpty {
        VStack {
          ContentUnavailableView(
            L10n.tr("No Songs Yet"),
            systemImage: "music.note",
            description: Text(L10n.tr("Add a folder in Settings to build your library."))
          )
          .padding(.top, 80)
          Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ScrollViewReader { proxy in
          ZStack(alignment: .bottomTrailing) {
            songListView(proxy: proxy)
            if !isSelecting {
              bottomFadeMask
                .allowsHitTesting(false)
            }
            locateCurrentTrackButton(proxy: proxy)
          }
        }
      }
    }
    .onGeometryChange(for: CGFloat.self) {
      $0.size.width
    } action: { newWidth in
      syncAvailableWidth(newWidth)
    }
    .navigationTitle(L10n.tr("Songs"))
    .onChange(of: library.tracks) { _, _ in
      refreshListSnapshot()
    }
    .onChange(of: playHistory.entries) { _, _ in
      refreshListSnapshot()
    }
    .onChange(of: sort) { _, _ in
      refreshListSnapshot()
    }
    .onChange(of: sortDirection) { _, _ in
      refreshListSnapshot()
    }
    .onChange(of: navigation.searchQuery) { _, _ in
      refreshListSnapshot()
    }
    .onChange(of: navigation.searchField) { _, _ in
      refreshListSnapshot()
    }
    .onChange(of: navigation.searchFocusTrigger) { _, trigger in
      guard trigger != lastHandledSearchFocusTrigger else { return }
      lastHandledSearchFocusTrigger = trigger
      expandSearch()
    }
    .toolbar {
      if !ids.isEmpty {
        ToolbarItemGroup(placement: .automatic) {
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

          sortMenu
          inlineToolbarSearch(searchText: searchTextBinding)
        }
      } else {
        ToolbarItem(placement: .automatic) {
          inlineToolbarSearch(searchText: searchTextBinding)
        }
      }
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if isSelecting {
        let orderedSelectedIDs = selectableIDs.filter { selectedTrackIDs.contains($0) }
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
            guard !orderedSelectedIDs.isEmpty else { return }
            for id in orderedSelectedIDs where !library.isFavourite(id) {
              library.toggleFavourite(id)
            }
            toastManager.show(L10n.tr("Added to favourites"), systemImage: "heart.fill")
            exitSelectionMode()
          },
          onAddToPlaylist: { playlistID in
            guard !orderedSelectedIDs.isEmpty else { return }
            library.add(orderedSelectedIDs, toPlaylist: playlistID)
            toastManager.show(L10n.tr("Added to playlist"), systemImage: "music.note.list")
            exitSelectionMode()
          },
          onCreatePlaylistAndAdd: {
            guard !orderedSelectedIDs.isEmpty else { return }
            newPlaylist.songCount = orderedSelectedIDs.count
            newPlaylist.create = { [library, orderedSelectedIDs, toastManager] name in
              library.add(orderedSelectedIDs, toPlaylist: library.createPlaylist(name: name))
              toastManager.show(L10n.tr("Added to playlist"), systemImage: "music.note.list")
            }
            exitSelectionMode()
          },
          onDelete: {
            let tracks = orderedSelectedIDs.compactMap { library.track($0) }
            guard !tracks.isEmpty else { return }
            batchDeleteRequest = BatchDeleteRequest(tracks: tracks)
          },
          onDone: {
            exitSelectionMode()
          }
        )
      }
    }
    .confirmationDialog(
      batchDeleteDialogTitle,
      isPresented: batchDeletePresentedBinding,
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
    .modifier(
      SearchDismissLifecycleModifier(
        isSearchPresented: navigation.isSearchPresented,
        isSearchingLocal: isSearchingLocal,
        isAnySearchVisible: isAnySearchVisible,
        onAppearSync: handleViewAppear,
        onDisappearSync: handleViewDisappear,
        onMonitorStateChange: handleSearchStateChange
      )
    )
  }

  private func handleViewAppear() {
    refreshListSnapshot()
    lastHandledSearchFocusTrigger = navigation.searchFocusTrigger
    if currentTrackInListID != nil {
      beginLocateButtonGrace()
    }
    if navigation.isSearchPresented || isSearchingLocal {
      isSearchExpanded = true
    }
    installDismissMonitorIfNeeded()
  }

  private func handleViewDisappear() {
    resetLocateButtonScrollState()
    removeDismissMonitor()
    if !navigation.isSearchPresented && !isSearchingLocal {
      isSearchExpanded = false
    }
  }

  private func handleSearchStateChange() {
    if navigation.isSearchPresented {
      isSearchExpanded = true
    } else if !isSearchingLocal {
      isSearchExpanded = false
    }
    installDismissMonitorIfNeeded()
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

  private var bottomFadeMask: some View {
    LinearGradient(
      stops: [
        .init(color: .clear, location: 0.0),
        .init(color: bottomFadeColor.opacity(0.45), location: 0.55),
        .init(color: bottomFadeColor.opacity(0.88), location: 1.0),
      ],
      startPoint: .top,
      endPoint: .bottom
    )
    .frame(maxWidth: .infinity)
    .frame(height: isSelecting ? 110 : 96)
    .ignoresSafeArea(edges: .bottom)
  }

  private var bottomFadeColor: Color {
    Color(nsColor: .windowBackgroundColor)
  }

  // MARK: - List & Locate Current Track

  @ViewBuilder
  private func songListView(proxy: ScrollViewProxy) -> some View {
    List {
      localListBody
    }
    .listStyle(.plain)
    .hiddenScrollBackgroundIfThemed(themeManager)
    .safeAreaInset(edge: .bottom, spacing: 0) {
      Color.clear
        .frame(height: SidebarRootView.floatingPlayerBottomClearance)
        .allowsHitTesting(false)
    }
    .refreshable {
      await library.rescan()
    }
    .onScrollGeometryChange(for: CGFloat.self) { geometry in
      geometry.contentOffset.y
    } action: { _, newOffset in
      if let last = lastScrollOffset {
        guard abs(newOffset - last) > 4 else { return }
        lastScrollOffset = newOffset
        cursorSyncToken &+= 1
        beginLocateButtonGrace()
      } else {
        lastScrollOffset = newOffset
      }
    }
  }

  private func beginLocateButtonGrace() {
    locateButtonGraceTask?.cancel()
    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
      isScrolling = true
    }
    locateButtonGraceTask = Task { @MainActor in
      try? await Task.sleep(for: .seconds(3))
      guard !Task.isCancelled else { return }
      withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
        isScrolling = false
      }
    }
  }

  private func resetLocateButtonScrollState() {
    locateButtonGraceTask?.cancel()
    locateButtonGraceTask = nil
    locateFollowUpTask?.cancel()
    locateFollowUpTask = nil
    lastScrollOffset = nil
    isScrolling = false
  }

  private func scrollToCurrentTrack(using proxy: ScrollViewProxy) {
    guard let targetID = currentTrackInListID else { return }
    locateFollowUpTask?.cancel()
    proxy.scrollTo(targetID, anchor: .center)
    locateFollowUpTask = Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(180))
      guard !Task.isCancelled, currentTrackInListID == targetID else { return }
      if reduceMotion {
        proxy.scrollTo(targetID, anchor: .center)
      } else {
        withAnimation(.easeOut(duration: 0.22)) {
          proxy.scrollTo(targetID, anchor: .center)
        }
      }
    }
  }

  @ViewBuilder
  private func locateCurrentTrackButton(proxy: ScrollViewProxy) -> some View {
    if canShowLocateButton {
      Button {
        scrollToCurrentTrack(using: proxy)
      } label: {
        Image(systemName: "scope")
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(Color.primary)
          .frame(width: 36, height: 36)
          .contentShape(Circle())
          .applyLocateSongLiquidGlass(accentColor: themeManager.accentColor)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(L10n.tr("Locate Current Song"))
      .help(L10n.tr("Locate Current Song"))
      .padding(.trailing, 20)
      .padding(.bottom, isSelecting ? 15 : 90)
      .transition(TimbreMotion.overlayBottomTransition(reduceMotion: reduceMotion))
      .zIndex(10)
    }
  }

  // MARK: - Toolbar Helpers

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

  private var sortMenu: some View {
    let localized = L10n.tr("Sort")
    return Menu {
      ForEach(SongSort.allCases) { option in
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

  // MARK: - Single-Row Inline Toolbar Search (macOS)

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
            navigation.isSearchPresented = true
          } else if !isSearchingLocal {
            navigation.isSearchPresented = false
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
    guard abs(newWidth - availableWidth) > 0.5 else { return }
    availableWidth = newWidth
  }

  private func expandSearch() {
    navigation.isSearchPresented = true
    searchFocusToken += 1
    isSearchExpanded = true
    installDismissMonitorIfNeeded()
  }

  private func dismissSearchFromOutside() {
    resignSearchFirstResponder()
    if !isSearchingLocal {
      navigation.isSearchPresented = false
      isSearchExpanded = false
    } else {
      isSearchExpanded = false
    }
  }

  private func collapseSearch() {
    resignSearchFirstResponder()
    navigation.updateSearchQueryFromUser("")
    navigation.clearSearchFieldTag()
    navigation.isSearchPresented = false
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

  private var batchDeletePresentedBinding: Binding<Bool> {
    Binding(
      get: { batchDeleteRequest != nil },
      set: { isPresented in
        if !isPresented {
          batchDeleteRequest = nil
        }
      }
    )
  }

  // MARK: - Local Library Body

  @ViewBuilder
  private var localListBody: some View {
    let currentSongs = listSnapshot.tracks
    let currentIDs = listSnapshot.trackIDs
    let showAlbumInSubtitle = isSearchingLocal
    let albumColumnWidth: CGFloat = availableWidth >= 760 ? 240 : (availableWidth >= 620 ? 180 : 0)
    let genreColumnWidth: CGFloat = availableWidth >= 980 ? 125 : 0
    let yearColumnWidth: CGFloat = availableWidth >= 1060 ? 64 : 0
    let playCountColumnWidth: CGFloat = availableWidth >= 1150 ? 76 : 0
    let activeSearchField = navigation.searchField
    let activeQuery = trimmedQuery
    let isSearchMode = isSearchingLocal
    let searchQueueName =
      isSearchMode ? SearchField.queueName(field: activeSearchField, query: activeQuery) : nil

    if isSearchMode && activeSearchField != .keyword {
      HStack(spacing: 8) {
        Image(systemName: "line.3.horizontal.decrease.circle.fill")
          .foregroundStyle(themeManager.accentColor)
        Text("\(activeSearchField.localizedTitle): \(activeQuery)")
          .font(.subheadline.weight(.medium))
          .lineLimit(1)
          .truncationMode(.tail)
        Spacer(minLength: 8)
        Button {
          navigation.clearSearchFieldTag()
        } label: {
          Text(L10n.tr("Clear Filter"))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
        }
        .font(.caption)
        .buttonStyle(.borderless)
        .layoutPriority(1)
      }
      .padding(Self.rowInsets)
      .frame(maxWidth: .infinity, alignment: .leading)
      .listRowSeparator(.hidden)
      .listRowInsets(EdgeInsets())
    }

    if currentSongs.isEmpty {
      ContentUnavailableView.search(text: activeQuery)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.top, 40)
        .listRowSeparator(.hidden)
    } else {
      let dividerIndent: CGFloat = isSelecting ? 104 : 72
      ForEach(Array(currentSongs.enumerated()), id: \.element.id) { index, track in
        let isSelected = selectedTrackIDs.contains(track.id)
        let isFavourite = library.isFavourite(track.id)
        let subtitleText =
          showAlbumInSubtitle
          ? "\(L10n.displayArtist(track.artist)) — \(L10n.displayAlbum(track.album))"
          : L10n.displayArtist(track.artist)

        let albumColumnText: String? =
          albumColumnWidth > 0 ? L10n.displayAlbum(track.album) : nil
        let genreColumnText: String? =
          genreColumnWidth > 0 ? track.displayGenre : nil
        let yearColumnText: String? =
          yearColumnWidth > 0 ? (track.year.map { "\($0)" } ?? "—") : nil
        let playCountValue = playHistory.count(for: track.id)
        let playCountColumnText: String? =
          playCountColumnWidth > 0 ? "\(playCountValue)" : nil
        let resolvedAlbum = resolvedAlbum(for: track)
        let isCurrentTrack = player.currentTrack?.id == track.id
        let isPlayingCurrentTrack = isCurrentTrack && player.isPlaying

        SongRowView(
          track: track,
          subtitle: subtitleText,
          albumColumnText: albumColumnText,
          albumColumnWidth: albumColumnWidth,
          genreColumnText: genreColumnText,
          genreColumnWidth: genreColumnWidth,
          yearColumnText: yearColumnText,
          yearColumnWidth: yearColumnWidth,
          playCountColumnText: playCountColumnText,
          playCountColumnWidth: playCountColumnWidth,
          rowInsets: Self.rowInsets,
          isSelected: isSelected,
          isSelecting: isSelecting,
          isFavourite: isFavourite,
          isAvailable: library.isAvailable(track),
          isCurrentTrack: isCurrentTrack,
          isPlayingCurrentTrack: isPlayingCurrentTrack,
          cursorSyncToken: cursorSyncToken,
          accentColor: themeManager.accentColor,
          showDivider: index < currentSongs.count - 1,
          dividerIndent: dividerIndent,
          onToggleFavourite: {
            library.toggleFavourite(track.id)
          },
          onArtistTap: {
            navigation.navigateToArtist(track.artist)
          },
          onAlbumTap: resolvedAlbum.map { album in
            { navigation.navigateToAlbum(album) }
          },
          onArtworkTap: {
            if isCurrentTrack {
              player.togglePlayPause()
            } else if let queueName = searchQueueName {
              player.playInNewQueue(currentIDs, startAt: index, name: queueName)
            } else {
              player.playInNamedQueue(currentIDs, name: "Songs", startAt: index)
            }
          },
          onSelect: {
            if isSelecting {
              if selectedTrackIDs.contains(track.id) {
                selectedTrackIDs.remove(track.id)
              } else {
                selectedTrackIDs.insert(track.id)
              }
            }
          }
        )
        .equatable()
        .listRowSeparator(.hidden)
        .listRowInsets(Self.fullBleedRowInsets)
        .id(track.id)
      }
    }
  }
}

private struct SongRowView: View, Equatable {
  let track: Track
  let subtitle: String
  let albumColumnText: String?
  let albumColumnWidth: CGFloat
  let genreColumnText: String?
  let genreColumnWidth: CGFloat
  let yearColumnText: String?
  let yearColumnWidth: CGFloat
  let playCountColumnText: String?
  let playCountColumnWidth: CGFloat
  let rowInsets: EdgeInsets
  let isSelected: Bool
  let isSelecting: Bool
  let isFavourite: Bool
  let isAvailable: Bool
  let isCurrentTrack: Bool
  let isPlayingCurrentTrack: Bool
  let cursorSyncToken: Int
  let accentColor: Color
  let showDivider: Bool
  let dividerIndent: CGFloat
  let onToggleFavourite: () -> Void
  let onArtistTap: () -> Void
  let onAlbumTap: (() -> Void)?
  let onArtworkTap: () -> Void
  let onSelect: () -> Void

  @State private var isHovered = false

  static func == (lhs: SongRowView, rhs: SongRowView) -> Bool {
    lhs.track == rhs.track && lhs.subtitle == rhs.subtitle
      && lhs.albumColumnText == rhs.albumColumnText
      && lhs.albumColumnWidth == rhs.albumColumnWidth
      && lhs.genreColumnText == rhs.genreColumnText
      && lhs.genreColumnWidth == rhs.genreColumnWidth
      && lhs.yearColumnText == rhs.yearColumnText
      && lhs.yearColumnWidth == rhs.yearColumnWidth
      && lhs.playCountColumnText == rhs.playCountColumnText
      && lhs.playCountColumnWidth == rhs.playCountColumnWidth
      && lhs.rowInsets == rhs.rowInsets
      && lhs.isSelected == rhs.isSelected && lhs.isSelecting == rhs.isSelecting
      && lhs.isFavourite == rhs.isFavourite && lhs.isAvailable == rhs.isAvailable
      && lhs.isCurrentTrack == rhs.isCurrentTrack
      && lhs.isPlayingCurrentTrack == rhs.isPlayingCurrentTrack
      && lhs.cursorSyncToken == rhs.cursorSyncToken
      && lhs.accentColor == rhs.accentColor && lhs.showDivider == rhs.showDivider
      && lhs.dividerIndent == rhs.dividerIndent
  }

  var body: some View {
    Group {
      if isSelecting {
        Button(action: onSelect) {
          rowContent
        }
        .buttonStyle(.plain)
      } else {
        rowContent
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var rowContent: some View {
    HStack(spacing: 10) {
      if isSelecting {
        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
          .font(.title3)
          .foregroundStyle(isSelected ? accentColor : Color.secondary)
      }
        TrackRow(
          track: track,
          subtitle: subtitle,
          albumColumnText: albumColumnText,
          albumColumnWidth: albumColumnWidth,
          genreColumnText: genreColumnText,
          genreColumnWidth: genreColumnWidth,
          yearColumnText: yearColumnText,
          yearColumnWidth: yearColumnWidth,
          playCountColumnText: playCountColumnText,
          playCountColumnWidth: playCountColumnWidth,
          trailingAccessory: !isSelecting && (isFavourite || isHovered)
            ? AnyView(favouriteButton)
            : nil,
          onArtistTap: isSelecting ? nil : onArtistTap,
          onAlbumTap: isSelecting ? nil : onAlbumTap,
          onArtworkTap: isSelecting ? nil : onArtworkTap,
          isRowHovered: isHovered,
          showsHoverPlayButton: !isSelecting && isAvailable,
          cursorSyncToken: cursorSyncToken
        )
    }
    .padding(rowInsets)
    .frame(maxWidth: .infinity, alignment: .leading)
    .contentShape(Rectangle())
    .background {
      if isHovered {
        Color.primary.opacity(0.045)
          .padding(.horizontal, -24)
      }
    }
    .overlay(alignment: .bottom) {
      if showDivider {
        AppDivider(leadingIndent: dividerIndent, opacity: 0.12)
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
        TrackMenuItems(ids: [track.id], favouriteID: track.id)
      }
    }
  }

  private var favouriteButton: some View {
    Button(action: onToggleFavourite) {
      Image(systemName: isFavourite ? "heart.fill" : "heart")
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(isFavourite ? accentColor : .secondary)
        .frame(width: 24, height: 24)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .help(isFavourite ? L10n.tr("Remove from Favourites") : L10n.tr("Add to Favourites"))
    .accessibilityLabel(
      isFavourite ? L10n.tr("Remove from Favourites") : L10n.tr("Add to Favourites")
    )
  }
}

extension View {
  @ViewBuilder
  fileprivate func applyLocateSongLiquidGlass(accentColor: Color) -> some View {
    if #available(macOS 26.0, *) {
      self
        .glassEffect(.regular.interactive(), in: .circle)
        .overlay {
          Circle()
            .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
            .allowsHitTesting(false)
        }
    } else {
      self
        .background(.regularMaterial, in: Circle())
        .overlay {
          Circle()
            .strokeBorder(accentColor.opacity(0.35), lineWidth: 0.75)
            .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.16), radius: 8, y: 3)
    }
  }
}

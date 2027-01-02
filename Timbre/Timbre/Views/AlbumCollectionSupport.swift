import AppKit
import SwiftUI

struct BatchDeleteRequest: Identifiable {
  let id = UUID()
  let tracks: [Track]
}

@MainActor
enum AlbumBatchActions {
  static func orderedTrackIDs(for albumIDs: Set<String>, in albums: [LibraryStore.Album])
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

  static func dialogTitle(for request: BatchDeleteRequest?) -> String {
    guard let tracks = request?.tracks, !tracks.isEmpty else { return "" }
    if tracks.count == 1, let first = tracks.first {
      return L10n.tr("Remove “%@”?", first.title)
    }
    return L10n.tr("Remove %@?", L10n.songCount(tracks.count))
  }

  static func dialogMessage(for tracks: [Track], library: LibraryStore) -> String {
    if tracks.count == 1, let track = tracks.first {
      let location = library.displayLocation(for: track)
      return
        "\(L10n.tr("File Name")): \(track.fileName)\n\(L10n.tr("Location")): \(location)\n\n\(L10n.tr("Moves the file to the Trash."))"
    }
    return L10n.tr("Moves the file to the Trash.")
  }

  static func addToFavourites(_ ids: [String], library: LibraryStore) {
    for id in ids where !library.isFavourite(id) {
      library.toggleFavourite(id)
    }
  }

  static func moveTracksToTrash(
    _ tracks: [Track],
    library: LibraryStore,
    lyricsStore: LyricsStore,
    toastManager: ToastManager,
    onError: (String) -> Void
  ) {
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
      onError(errors.joined(separator: "\n"))
    }
  }
}

struct AlbumToolbarIconButton: View {
  let systemImage: String
  let title: String
  let action: () -> Void

  var body: some View {
    let localized = L10n.tr(title)
    Button(action: action) {
      Image(systemName: systemImage)
    }
    .help(localized)
    .accessibilityLabel(localized)
  }
}

struct AlbumCollectionSheetsModifier: ViewModifier {
  @Binding var batchDeleteRequest: BatchDeleteRequest?
  @Binding var batchDeleteError: String?
  @Binding var showCreatePlaylistSheet: Bool
  @Binding var newPlaylistName: String
  @Binding var pendingPlaylistTrackIDs: [String]
  @Binding var batchEditTarget: BatchEditTarget?
  let onExitSelection: () -> Void

  @Environment(LibraryStore.self) private var library
  @Environment(\.lyricsStore) private var lyricsStore
  @Environment(\.languageManager) private var languageManager
  @Environment(\.themeManager) private var themeManager
  @Environment(\.toastManager) private var toastManager

  func body(content: Content) -> some View {
    content
      .confirmationDialog(
        AlbumBatchActions.dialogTitle(for: batchDeleteRequest),
        isPresented: Binding(
          get: { batchDeleteRequest != nil },
          set: { if !$0 { batchDeleteRequest = nil } }
        ),
        titleVisibility: .visible,
        presenting: batchDeleteRequest
      ) { request in
        Button(L10n.tr("Move to Trash"), role: .destructive) {
          AlbumBatchActions.moveTracksToTrash(
            request.tracks,
            library: library,
            lyricsStore: lyricsStore,
            toastManager: toastManager
          ) { message in
            batchDeleteError = message
          }
          batchDeleteRequest = nil
          onExitSelection()
        }
        Button(L10n.tr("Cancel"), role: .cancel) {}
      } message: { request in
        Text(AlbumBatchActions.dialogMessage(for: request.tracks, library: library))
      }
      .alert(
        L10n.tr("Couldn’t Delete"),
        isPresented: Binding(
          get: { batchDeleteError != nil },
          set: { if !$0 { batchDeleteError = nil } }
        )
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
              onExitSelection()
            }
            .buttonStyle(.borderedProminent)
          }
        }
        .padding(20)
        .frame(minWidth: 300)
      }
      .sheet(item: $batchEditTarget) { target in
        BatchEditSheet(trackIDs: target.trackIDs, library: library) {
          onExitSelection()
        }
        .environment(library)
        .environment(\.languageManager, languageManager)
        .environment(\.locale, languageManager.effectiveLocale)
        .applyTheme(themeManager)
      }
  }
}

private struct EmptyStateTopEdgeModifier: ViewModifier {
  let isEmptyState: Bool

  func body(content: Content) -> some View {
    if #available(macOS 26.0, *) {
      content.scrollEdgeEffectStyle(isEmptyState ? .soft : .automatic, for: .top)
    } else {
      content
    }
  }
}

struct AlbumCollectionContainer<ExtraMenu: View>: View {
  let navTitle: String
  let emptyTitle: String
  let emptySystemImage: String
  let emptyDescription: String
  let sourceAlbums: [LibraryStore.Album]
  let isTopLevelActive: @MainActor (AppNavigation) -> Bool
  private let showsSortMenu: Bool
  private let sortBinding: Binding<AlbumSort>?
  private let sortDirectionBinding: Binding<AlbumSortDirection>?
  @ViewBuilder let extraMenuContent: () -> ExtraMenu

  init(
    navTitle: String,
    emptyTitle: String,
    emptySystemImage: String,
    emptyDescription: String,
    sourceAlbums: [LibraryStore.Album],
    isTopLevelActive: @escaping @MainActor (AppNavigation) -> Bool,
    sort: Binding<AlbumSort>,
    sortDirection: Binding<AlbumSortDirection>,
    @ViewBuilder extraMenuContent: @escaping () -> ExtraMenu
  ) {
    self.navTitle = navTitle
    self.emptyTitle = emptyTitle
    self.emptySystemImage = emptySystemImage
    self.emptyDescription = emptyDescription
    self.sourceAlbums = sourceAlbums
    self.isTopLevelActive = isTopLevelActive
    self.showsSortMenu = true
    self.sortBinding = sort
    self.sortDirectionBinding = sortDirection
    self.extraMenuContent = extraMenuContent
  }

  init(
    navTitle: String,
    emptyTitle: String,
    emptySystemImage: String,
    emptyDescription: String,
    sourceAlbums: [LibraryStore.Album],
    isTopLevelActive: @escaping @MainActor (AppNavigation) -> Bool,
    @ViewBuilder extraMenuContent: @escaping () -> ExtraMenu
  ) {
    self.navTitle = navTitle
    self.emptyTitle = emptyTitle
    self.emptySystemImage = emptySystemImage
    self.emptyDescription = emptyDescription
    self.sourceAlbums = sourceAlbums
    self.isTopLevelActive = isTopLevelActive
    self.showsSortMenu = false
    self.sortBinding = nil
    self.sortDirectionBinding = nil
    self.extraMenuContent = extraMenuContent
  }

  private var activeSort: AlbumSort {
    sortBinding?.wrappedValue ?? .dateAdded
  }

  private var activeSortDirection: AlbumSortDirection {
    sortDirectionBinding?.wrappedValue ?? .descending
  }

  @Environment(LibraryStore.self) private var library
  @Environment(\.appNavigation) private var navigation
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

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

  private var isEmptyState: Bool {
    sourceAlbums.isEmpty || cachedFilteredAlbums.isEmpty
  }

  private var searchFieldWidth: CGFloat {
    switch availableWidth {
    case ..<340: 76
    case ..<400: 96
    case ..<460: 116
    case ..<520: 136
    case ..<620: 150
    default: 210
    }
  }

  private func ascending(_ a: String, _ b: String) -> Bool {
    a.localizedStandardCompare(b) == .orderedAscending
  }

  private func genre(for album: LibraryStore.Album) -> String {
    library.tracks(album.trackIDs).lazy.map(\.displayGenre).first { !$0.isEmpty } ?? ""
  }

  private func dateAdded(for album: LibraryStore.Album) -> Date {
    library.tracks(album.trackIDs).map(\.dateAdded).max() ?? .distantPast
  }

  private func computeSortedAlbums() -> [LibraryStore.Album] {
    guard showsSortMenu else {
      return sourceAlbums.sorted {
        let d0 = dateAdded(for: $0)
        let d1 = dateAdded(for: $1)
        if d0 != d1 {
          return d0 > d1
        }
        return ascending(L10n.displayAlbum($0.title), L10n.displayAlbum($1.title))
      }
    }
    let isDescending = activeSortDirection == .descending
    switch activeSort {
    case .title:
      return sourceAlbums.sorted {
        let cmp = $0.title.localizedStandardCompare($1.title)
        if cmp != .orderedSame {
          return isDescending ? (cmp == .orderedDescending) : (cmp == .orderedAscending)
        }
        return ascending(L10n.displayArtist($0.artist), L10n.displayArtist($1.artist))
      }
    case .artist:
      return sourceAlbums.sorted {
        let a0 = L10n.displayArtist($0.artist)
        let a1 = L10n.displayArtist($1.artist)
        if a0 != a1 {
          let cmp = a0.localizedStandardCompare(a1)
          return isDescending ? (cmp == .orderedDescending) : (cmp == .orderedAscending)
        }
        return ascending(L10n.displayAlbum($0.title), L10n.displayAlbum($1.title))
      }
    case .year:
      return sourceAlbums.sorted {
        let y0 = ($0.year ?? 0) > 0 ? ($0.year ?? 0) : Int.min
        let y1 = ($1.year ?? 0) > 0 ? ($1.year ?? 0) : Int.min
        if y0 != y1 {
          return isDescending ? (y0 > y1) : (y0 < y1)
        }
        return ascending(L10n.displayAlbum($0.title), L10n.displayAlbum($1.title))
      }
    case .genre:
      return sourceAlbums.sorted {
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
      return sourceAlbums.sorted {
        let d0 = dateAdded(for: $0)
        let d1 = dateAdded(for: $1)
        if d0 != d1 {
          return d0 > d1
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
    let q = trimmedQuery
    let next =
      q.isEmpty
      ? cachedSortedAlbums
      : cachedSortedAlbums.filter { album in
        album.title.localizedCaseInsensitiveContains(q)
          || L10n.displayAlbum(album.title).localizedCaseInsensitiveContains(q)
          || album.artist.localizedCaseInsensitiveContains(q)
          || L10n.displayArtist(album.artist).localizedCaseInsensitiveContains(q)
          || (album.year.map { String($0).contains(q) } ?? false)
      }
    cachedFilteredAlbums = next
    cachedSelectableIDs = next.map(\.id)
    cachedSelectableIDSet = Set(cachedSelectableIDs)
  }

  private func exitSelectionMode() {
    isSelecting = false
    selectedAlbumIDs.removeAll()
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

  private func collapseSearch() {
    resignSearchFirstResponder()
    searchQuery = ""
    isSearchPresented = false
    isSearchExpanded = false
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

  private func resignSearchFirstResponder() {
    let activeField: NSView? = inlineSearchFieldRef.field
    if let window = activeField?.window {
      let editor = (activeField as? NSTextField)?.currentEditor()
      if window.firstResponder === activeField
        || (editor != nil && window.firstResponder === editor)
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

  @MainActor
  private func installDismissMonitorIfNeeded() {
    removeDismissMonitor()
    guard isSearchActive else { return }

    dismissEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
      guard let targetView = inlineSearchFieldRef.field,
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
        let editor = textField.currentEditor()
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

  private var sortMenu: some View {
    let localized = showsSortMenu ? L10n.tr("Sort") : L10n.tr("Time Range")
    return Menu {
      extraMenuContent()

      if showsSortMenu, let sortBinding, let sortDirectionBinding {
        ForEach(AlbumSort.allCases) { option in
          Toggle(
            option.localizedTitle,
            isOn: Binding(
              get: { sortBinding.wrappedValue == option },
              set: { if $0 { sortBinding.wrappedValue = option } }
            )
          )
        }

        Divider()

        Toggle(
          L10n.tr("Ascending"),
          isOn: Binding(
            get: { sortDirectionBinding.wrappedValue == .ascending },
            set: { if $0 { sortDirectionBinding.wrappedValue = .ascending } }
          )
        )
        Toggle(
          L10n.tr("Descending"),
          isOn: Binding(
            get: { sortDirectionBinding.wrappedValue == .descending },
            set: { if $0 { sortDirectionBinding.wrappedValue = .descending } }
          )
        )
      }
    } label: {
      Image(systemName: showsSortMenu ? "arrow.up.arrow.down" : "line.3.horizontal.decrease.circle")
    }
    .help(localized)
    .accessibilityLabel(localized)
  }

  var body: some View {
    let validSelected = isSelecting ? selectedAlbumIDs.intersection(cachedSelectableIDSet) : []
    let allSelected =
      !cachedSelectableIDs.isEmpty && validSelected.count == cachedSelectableIDs.count
    let selectedOrderedTrackIDs =
      isSelecting
      ? AlbumBatchActions.orderedTrackIDs(for: validSelected, in: cachedFilteredAlbums) : []

    ScrollView {
      VStack(spacing: 0) {
        if sourceAlbums.isEmpty {
          ContentUnavailableView(
            L10n.tr(emptyTitle),
            systemImage: emptySystemImage,
            description: Text(L10n.tr(emptyDescription))
          )
          .frame(maxWidth: .infinity)
          .padding(.top, 80)
        } else if cachedFilteredAlbums.isEmpty {
          ContentUnavailableView.search(text: trimmedQuery)
            .frame(maxWidth: .infinity)
            .padding(.top, 80)
        } else {
          AlbumGrid(
            albums: cachedFilteredAlbums,
            availableWidth: availableWidth,
            centered: true,
            showsArtistSubtitle: true,
            cursorSyncToken: lastHandledCurrentPageSearchTrigger,
            onSelectArtist: { navigation.navigateToArtist($0) },
            isSelecting: isSelecting,
            selectedAlbumIDs: validSelected,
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
    .modifier(EmptyStateTopEdgeModifier(isEmptyState: isEmptyState))
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if isSelecting {
        BatchSelectionBottomBar(
          selectedCount: validSelected.count,
          totalCount: cachedSelectableIDs.count,
          playlists: library.playlists,
          onToggleSelectAll: {
            selectedAlbumIDs = allSelected ? [] : cachedSelectableIDSet
          },
          onAddToFavourites: {
            guard !selectedOrderedTrackIDs.isEmpty else { return }
            AlbumBatchActions.addToFavourites(selectedOrderedTrackIDs, library: library)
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
            let tracks = selectedOrderedTrackIDs.compactMap { library.track($0) }
            guard !tracks.isEmpty else { return }
            batchDeleteRequest = BatchDeleteRequest(tracks: tracks)
          },
          onDone: exitSelectionMode
        )
      } else {
        Color.clear
          .frame(height: SidebarRootView.floatingPlayerBottomClearance)
          .allowsHitTesting(false)
      }
    }
    .modifier(
      AlbumCollectionSheetsModifier(
        batchDeleteRequest: $batchDeleteRequest,
        batchDeleteError: $batchDeleteError,
        showCreatePlaylistSheet: $showCreatePlaylistSheet,
        newPlaylistName: $newPlaylistName,
        pendingPlaylistTrackIDs: $pendingPlaylistTrackIDs,
        batchEditTarget: $batchEditTarget,
        onExitSelection: exitSelectionMode
      )
    )
    .onGeometryChange(for: CGFloat.self) { proxy in
      StableCardGridLayout.availableContentWidth(
        containerWidth: proxy.size.width, horizontalPadding: 16)
    } action: { newWidth in
      syncAvailableWidth(newWidth)
    }
    .onPreferenceChange(DetailViewActivePreferenceKey.self) { childDetailActive = $0 }
    .overlay(alignment: .bottom) {
      if !childDetailActive && navigation.sidebarDetailPath.isEmpty
        && navigation.libraryPath.isEmpty
      {
        BottomFadeMask(height: isSelecting ? 112 : 96)
          .allowsHitTesting(false)
      }
    }
    .navigationTitle(L10n.tr(navTitle))
    .modifier(AlbumsInlineNavTitleModifier())
    .toolbar {
      ToolbarItemGroup(placement: .automatic) {
        if !cachedSelectableIDs.isEmpty {
          if isSelecting {
            AlbumToolbarIconButton(
              systemImage: allSelected ? "checklist.checked" : "checklist",
              title: allSelected ? "Deselect All" : "Select All"
            ) {
              selectedAlbumIDs = allSelected ? [] : cachedSelectableIDSet
            }
            if !selectedOrderedTrackIDs.isEmpty {
              AlbumToolbarIconButton(systemImage: "tag", title: "Edit Tags") {
                batchEditTarget = BatchEditTarget(trackIDs: selectedOrderedTrackIDs)
              }
            }
            AlbumToolbarIconButton(systemImage: "xmark.circle", title: "Done") {
              exitSelectionMode()
            }
          } else {
            AlbumToolbarIconButton(systemImage: "checkmark.circle", title: "Select") {
              selectedAlbumIDs.removeAll()
              isSelecting = true
            }
          }
        }

        if !isSelecting && (!showsSortMenu || !sourceAlbums.isEmpty) {
          sortMenu
        }

        if !isSelecting {
          if isSearchActive {
            MacSearchFieldRepresentable(
              placeholder: L10n.tr("Search"),
              text: $searchQuery,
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
              onEscape: collapseSearch
            )
            .padding(.leading, 4)
            .frame(width: searchFieldWidth, height: 24)
          } else {
            AlbumToolbarIconButton(
              systemImage: "magnifyingglass", title: "Search", action: expandSearch)
          }
        }
      }
    }
    .modifier(
      SearchDismissLifecycleModifier(
        isSearchPresented: isSearchPresented,
        isSearchingLocal: isSearchingLocal,
        isAnySearchVisible: isSearchActive,
        onAppearSync: {
          rebuildSortedCache()
          if isSearchPresented || isSearchingLocal { isSearchExpanded = true }
          installDismissMonitorIfNeeded()
        },
        onDisappearSync: {
          removeDismissMonitor()
          if !isSearchPresented && !isSearchingLocal { isSearchExpanded = false }
        },
        onMonitorStateChange: {
          if isSearchPresented {
            isSearchExpanded = true
          } else if !isSearchingLocal {
            isSearchExpanded = false
          }
          installDismissMonitorIfNeeded()
        }
      )
    )
    .onAppear {
      lastHandledCurrentPageSearchTrigger = navigation.currentPageSearchFocusTrigger
      rebuildSortedCache()
    }
    .onChange(of: activeSort) { _, _ in rebuildSortedCache() }
    .onChange(of: activeSortDirection) { _, _ in rebuildSortedCache() }
    .onChange(of: searchQuery) { _, _ in rebuildFilteredCache() }
    .onChange(of: sourceAlbums) { _, newAlbums in
      let validIDs = Set(newAlbums.map(\.id))
      selectedAlbumIDs.formIntersection(validIDs)
      if validIDs.isEmpty && isSelecting { exitSelectionMode() }
      rebuildSortedCache()
    }
    .onChange(of: navigation.currentPageSearchFocusTrigger) { _, trigger in
      guard trigger != lastHandledCurrentPageSearchTrigger else { return }
      lastHandledCurrentPageSearchTrigger = trigger
      guard isTopLevelActive(navigation),
        navigation.sidebarDetailPath.isEmpty,
        navigation.libraryPath.isEmpty
      else { return }
      if isSelecting { exitSelectionMode() }
      expandSearch()
    }
  }
}

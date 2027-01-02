import SwiftUI
import UniformTypeIdentifiers

enum SidebarItem: Hashable {
  case recentlyAdded, songs, albums, artists, genres, playlists, favourites
  case playlist(UUID)
  case queues, stats, settings
}

enum LibrarySidebarItem: String, CaseIterable, Identifiable {
  case recentlyAdded, songs, albums, artists, genres

  var id: String { rawValue }

  var sidebarItem: SidebarItem {
    switch self {
    case .recentlyAdded: .recentlyAdded
    case .songs: .songs
    case .albums: .albums
    case .artists: .artists
    case .genres: .genres
    }
  }

  var titleKey: String {
    switch self {
    case .recentlyAdded: "Recently Added"
    case .songs: "Songs"
    case .albums: "Albums"
    case .artists: "Artists"
    case .genres: "Genres"
    }
  }

  var systemImage: String {
    switch self {
    case .recentlyAdded: "clock"
    case .songs: "music.note"
    case .albums: "square.stack"
    case .artists: "music.mic"
    case .genres: "guitars"
    }
  }

  static let defaultStorageValue: String = allCases.map(\.rawValue).joined(separator: ",")

  static func decodeSet(from rawValue: String) -> Set<LibrarySidebarItem> {
    let parsed = Set(
      rawValue
        .split(separator: ",")
        .compactMap {
          LibrarySidebarItem(rawValue: String($0).trimmingCharacters(in: .whitespaces))
        }
    )
    return parsed.isEmpty ? Set(allCases) : parsed
  }

  static func encodeSet(_ items: Set<LibrarySidebarItem>) -> String {
    let ordered = allCases.filter { items.contains($0) }
    let finalItems = ordered.isEmpty ? allCases : ordered
    return finalItems.map(\.rawValue).joined(separator: ",")
  }
}

private struct SidebarInspectorInlineNavTitleModifier: ViewModifier {
  func body(content: Content) -> some View {
    content
  }
}

private struct BottomFadeMaskModifier: ViewModifier {
  var fadeHeight: CGFloat = 28

  func body(content: Content) -> some View {
    content.mask {
      GeometryReader { proxy in
        let height = proxy.size.height
        let effectiveFade = max(min(fadeHeight, height * 0.25), 0)
        VStack(spacing: 0) {
          Color.black
          LinearGradient(
            colors: [.black, .clear],
            startPoint: .top,
            endPoint: .bottom
          )
          .frame(height: effectiveFade)
        }
      }
    }
  }
}

private nonisolated struct DetailHorizontalBounds: Equatable, Sendable {
  var leadingInset: CGFloat = 0
  var trailingInset: CGFloat = 0
}

struct SidebarRootView: View {
  static let sidebarMinWidth: CGFloat = 200
  static let sidebarIdealWidth: CGFloat = 224
  static let sidebarMaxWidth: CGFloat = 280
  static let threeColumnMinWidth: CGFloat = 1020
  static let floatingPlayerBottomClearance: CGFloat = 88
  static let inspectorMinWidth: CGFloat = 240
  static let inspectorDefaultWidth: CGFloat = 320
  static let inspectorMaxWidth: CGFloat = 420

  static func shouldCollapseLeadingSidebar(
    forWindowWidth width: CGFloat,
    inspectorPresented: Bool
  ) -> Bool {
    inspectorPresented && width.isFinite && width > 0 && width < threeColumnMinWidth
  }

  let isPlayerTransitionActive: Bool
  let openPlayer: () -> Void
  @Environment(LibraryStore.self) private var library
  @Environment(PlayerController.self) private var player
  @Environment(QueueStore.self) private var queues
  @Environment(PlayHistoryStore.self) private var history
  @Environment(NewPlaylistPrompt.self) private var newPlaylist
  @Environment(SongInfoPrompt.self) private var songInfo
  @Environment(DeleteItemPrompt.self) private var deletePrompt: DeleteItemPrompt?
  @Environment(\.appNavigation) private var navigation
  @Environment(\.lyricsStore) private var lyricsStore
  @Environment(\.languageManager) private var languageManager
  @Environment(\.themeManager) private var themeManager
  @Environment(\.toastManager) private var toastManager
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.updateManager) private var updateManager
  @State private var lyricsPreferences = LyricsPreferencesStore()
  @State private var columnVisibility: NavigationSplitViewVisibility
  @State private var rootWidth: CGFloat
  @State private var didAutoHideSidebarForInspector: Bool
  @State private var isInspectorTransitionActive = false
  @State private var lastValidSelection: SidebarItem = .songs
  @State private var lastSidePanel: SidePanel = .queue
  @State private var renamingPlaylist: Playlist?
  @State private var isDropTargeted = false
  @State private var detailBounds = DetailHorizontalBounds()
  @State private var detailStackResetID = UUID()
  @State private var isEditingLibraryItems = false
  @AppStorage("sidebarVisibleLibraryItems") private var visibleLibraryItemsRaw: String =
    LibrarySidebarItem.defaultStorageValue
  @AppStorage("inspectorColumnWidth") private var savedInspectorColumnWidth: Double =
    Double(SidebarRootView.inspectorDefaultWidth)

  private var visibleLibraryItems: Set<LibrarySidebarItem> {
    LibrarySidebarItem.decodeSet(from: visibleLibraryItemsRaw)
  }

  private var orderedVisibleLibraryItems: [LibrarySidebarItem] {
    let set = visibleLibraryItems
    return LibrarySidebarItem.allCases.filter { set.contains($0) }
  }

  private var clampedInspectorColumnWidth: CGFloat {
    let current = CGFloat(savedInspectorColumnWidth)
    guard current.isFinite, current > 0 else { return Self.inspectorDefaultWidth }
    return min(max(current, Self.inspectorMinWidth), Self.inspectorMaxWidth)
  }

  init(
    initialWindowWidth: CGFloat = 0,
    initialInspectorPresented: Bool = false,
    isPlayerTransitionActive: Bool = false,
    openPlayer: @escaping () -> Void
  ) {
    let shouldCollapse = Self.shouldCollapseLeadingSidebar(
      forWindowWidth: initialWindowWidth,
      inspectorPresented: initialInspectorPresented
    )
    _columnVisibility = State(initialValue: shouldCollapse ? .detailOnly : .all)
    _rootWidth = State(initialValue: initialWindowWidth)
    _didAutoHideSidebarForInspector = State(initialValue: shouldCollapse)
    self.isPlayerTransitionActive = isPlayerTransitionActive
    self.openPlayer = openPlayer
  }

  private var activeSelection: SidebarItem {
    let current = navigation.sidebarSelection ?? lastValidSelection
    return current == .queues ? lastValidSelection : current
  }

  private var isInspectorPresented: Bool {
    navigation.sidePanel != nil
  }

  var body: some View {
    @Bindable var navigation = navigation
    ZStack(alignment: .bottom) {
      splitView
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { proxy in
          proxy.size.width
        } action: { newWidth in
          guard !isPlayerTransitionActive else { return }
          guard abs(newWidth - rootWidth) > 1.5 || rootWidth == 0 else { return }
          rootWidth = newWidth
          syncSidebarVisibilityForInspector(
            inspectorPresented: isInspectorPresented,
            windowWidth: newWidth
          )
        }

      PlayerBar(
        sidePanel: $navigation.sidePanel,
        onOpen: openPlayer
      )
      .padding(.leading, max(0, detailBounds.leadingInset))
      .padding(.trailing, max(0, detailBounds.trailingInset))
      .compositingGroup()
      .zIndex(20)
    }
    .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
    .overlay {
      if isDropTargeted {
        dropOverlayBanner
      }
    }
    .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
      handleDroppedProviders(providers)
    }
    .onAppear {
      if let selection = navigation.sidebarSelection, selection != .queues {
        lastValidSelection = selection
      } else {
        lastValidSelection = .songs
        if navigation.sidebarSelection == .queues {
          navigation.selectSidebar(.songs)
        }
      }
      reconcileSelectionWithVisibleLibraryItems()
      if let sidePanel = navigation.sidePanel {
        lastSidePanel = sidePanel
      }
      syncSidebarVisibilityForInspector(
        inspectorPresented: isInspectorPresented,
        windowWidth: rootWidth
      )
    }
    .onChange(of: navigation.sidePanel) { _, newValue in
      if let newValue {
        lastSidePanel = newValue
      }
      syncSidebarVisibilityForInspector(
        inspectorPresented: newValue != nil,
        windowWidth: rootWidth
      )
    }
    .onChange(of: navigation.sidebarSelection) { oldValue, newValue in
      guard let newValue, newValue != .queues else {
        navigation.sidebarSelection = lastValidSelection
        return
      }
      lastValidSelection = newValue
      if oldValue != newValue {
        if navigation.suppressNextSidebarSelectionReset {
          navigation.suppressNextSidebarSelectionReset = false
        } else {
          let hadSubRoute =
            !navigation.sidebarDetailPath.isEmpty || navigation.isLyricsSourcesPresented
          navigation.resetSidebarDetailPath()
          if hadSubRoute {
            detailStackResetID = UUID()
          }
        }
        if oldValue == .songs
          && navigation.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
          navigation.isSearchPresented = false
        }
      }
    }
    .onChange(of: library.playlists.map(\.id)) { _, ids in
      if case .playlist(let id) = activeSelection, !ids.contains(id) {
        navigation.selectSidebar(.playlists)
      }
    }
  }

  private func toggleLibraryItemVisibility(_ item: LibrarySidebarItem) {
    var current = visibleLibraryItems
    if current.contains(item) {
      guard current.count > 1 else { return }
      current.remove(item)
    } else {
      current.insert(item)
    }
    visibleLibraryItemsRaw = LibrarySidebarItem.encodeSet(current)
    reconcileSelectionWithVisibleLibraryItems(visibleSet: current)
  }

  private func reconcileSelectionWithVisibleLibraryItems(
    visibleSet: Set<LibrarySidebarItem>? = nil
  ) {
    let allowed = visibleSet ?? visibleLibraryItems
    let allowedSidebarItems = Set(allowed.map(\.sidebarItem))
    let isLibrarySelection: Bool = {
      switch activeSelection {
      case .recentlyAdded, .songs, .albums, .artists, .genres: true
      default: false
      }
    }()
    guard isLibrarySelection, !allowedSidebarItems.contains(activeSelection) else { return }
    let fallback =
      (allowed.contains(.songs)
      ? LibrarySidebarItem.songs : LibrarySidebarItem.allCases.first { allowed.contains($0) })?
      .sidebarItem
      ?? .songs
    lastValidSelection = fallback
    navigation.selectSidebar(fallback)
  }

  private func resetDetailNavigationStack() {
    navigation.resetSidebarDetailPath()
    detailStackResetID = UUID()
  }

  private func syncSidebarVisibilityForInspector(
    inspectorPresented: Bool,
    windowWidth: CGFloat
  ) {
    if Self.shouldCollapseLeadingSidebar(
      forWindowWidth: windowWidth,
      inspectorPresented: inspectorPresented
    ) {
      if columnVisibility != .detailOnly {
        didAutoHideSidebarForInspector = true
        withAnimation(TimbreMotion.panelToggle(reduceMotion: reduceMotion)) {
          columnVisibility = .detailOnly
        }
      }
    } else if didAutoHideSidebarForInspector {
      didAutoHideSidebarForInspector = false
      if columnVisibility == .detailOnly {
        withAnimation(TimbreMotion.panelToggle(reduceMotion: reduceMotion)) {
          columnVisibility = .all
        }
      }
    }
  }

  private func setSidePanel(_ newValue: SidePanel?) {
    isInspectorTransitionActive = true
    if reduceMotion {
      var transaction = Transaction()
      transaction.disablesAnimations = true
      withTransaction(transaction) {
        navigation.sidePanel = newValue
      }
    } else {
      withAnimation(TimbreMotion.panelToggle(reduceMotion: reduceMotion)) {
        navigation.sidePanel = newValue
      }
    }
    DispatchQueue.main.async {
      isInspectorTransitionActive = false
    }
  }

  private func handleSelection(_ item: SidebarItem) {
    guard item != .queues else {
      setSidePanel(.queue)
      return
    }
    lastValidSelection = item
    if activeSelection == item {
      resetDetailNavigationStack()
      return
    }
    if activeSelection == .songs
      && navigation.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    {
      navigation.isSearchPresented = false
    }
    navigation.selectSidebar(item)
  }

  private var splitView: some View {
    @Bindable var navigation = navigation
    return NavigationSplitView(columnVisibility: $columnVisibility) {
      sidebar
        .modifier(SidebarPaneModifier(themeManager: themeManager))
        .animation(TimbreMotion.panelToggle(reduceMotion: reduceMotion), value: columnVisibility)
    } detail: {
      NavigationStack(path: $navigation.sidebarDetailPath) {
        detail
          .background { ThemeBackdropView(role: .mainContent) }
          .navigationDestination(for: LibraryStore.Album.self) { album in
            AlbumDetailView(album: album)
          }
          .navigationDestination(for: String.self) { artist in
            ArtistDetailView(artist: artist)
          }
          .navigationDestination(for: GenreRoute.self) { route in
            GenreDetailView(genre: route.name)
          }
      }
      .id(detailStackResetID)
      .onGeometryChange(for: DetailHorizontalBounds.self) { proxy in
        let frame = proxy.frame(in: .named("SidebarRootSpace"))
        let leading = max(0, frame.minX)
        let trailing = rootWidth > frame.maxX ? max(0, rootWidth - frame.maxX) : 0
        let roundedLeading = (leading * 2).rounded() / 2
        let roundedTrailing = (trailing * 2).rounded() / 2
        return DetailHorizontalBounds(leadingInset: roundedLeading, trailingInset: roundedTrailing)
      } action: { newBounds in
        guard !isPlayerTransitionActive else { return }
        if abs(newBounds.leadingInset - detailBounds.leadingInset) >= 2.0
          || abs(newBounds.trailingInset - detailBounds.trailingInset) >= 2.0
        {
          detailBounds = newBounds
        }
      }
      .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
    }
    .coordinateSpace(name: "SidebarRootSpace")
    .navigationSplitViewStyle(.balanced)
    .inspector(
      isPresented: Binding(
        get: { isInspectorPresented },
        set: { show in
          if !show { setSidePanel(nil) }
        })
    ) {
      if isInspectorPresented {
        inspectorContent
          .transaction { transaction in
            if !isInspectorTransitionActive {
              transaction.animation = nil
            }
          }
      }
    }
  }

  @ViewBuilder
  private var inspectorContent: some View {
    let base =
      panel
      .inspectorColumnWidth(
        min: Self.inspectorMinWidth,
        ideal: clampedInspectorColumnWidth,
        max: Self.inspectorMaxWidth
      )
      .environment(library)
      .environment(player)
      .environment(queues)
      .environment(history)
      .environment(newPlaylist)
      .environment(songInfo)
      .environment(lyricsPreferences)
      .environment(\.appNavigation, navigation)
      .environment(\.lyricsStore, lyricsStore)
      .environment(\.languageManager, languageManager)
      .environment(\.locale, languageManager.effectiveLocale)
      .applyTheme(themeManager)
      .modifier(SidebarPaneModifier(themeManager: themeManager))
    if let deletePrompt {
      base.environment(deletePrompt)
    } else {
      base
    }
  }

  private var sidebar: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 2) {
        sidebarRow(.stats, L10n.tr("Stats"), "chart.bar")
        SidebarRowButton(
          title: L10n.tr("Settings"),
          icon: "gearshape",
          isSelected: activeSelection == .settings
        ) {
          handleSelection(.settings)
        }

        LibrarySectionHeader(
          title: L10n.tr("Library"),
          isEditing: $isEditingLibraryItems
        )
        .padding(.horizontal, 10)
        .padding(.top, 12)
        .padding(.bottom, 2)

        let itemsToRender =
          isEditingLibraryItems ? LibrarySidebarItem.allCases : orderedVisibleLibraryItems
        ForEach(itemsToRender) { item in
          let isChecked = visibleLibraryItems.contains(item)
          let canUncheck = visibleLibraryItems.count > 1 || !isChecked
          SidebarRowButton(
            title: L10n.tr(item.titleKey),
            icon: item.systemImage,
            isSelected: !isEditingLibraryItems && activeSelection == item.sidebarItem,
            isEditing: isEditingLibraryItems,
            isChecked: isChecked,
            canToggleCheck: canUncheck
          ) {
            if isEditingLibraryItems {
              toggleLibraryItemVisibility(item)
            } else {
              handleSelection(item.sidebarItem)
            }
          }
        }

        PlaylistSectionHeader(
          title: L10n.tr("Playlists"),
          onAdd: {
            newPlaylist.songCount = nil
            newPlaylist.create = { [library] name in library.createPlaylist(name: name) }
          }
        )
        .padding(.horizontal, 10)
        .padding(.top, 12)
        .padding(.bottom, 2)

        sidebarRow(.playlists, L10n.tr("All Playlists"), "square.grid.2x2")
        let favIDs = library.orderedFavourites(history: history).map(\.id)
        sidebarRow(
          .favourites, L10n.tr("Favourites"), "heart", badgeCount: library.favourites.count
        )
        .contextMenu {
          if !favIDs.isEmpty {
            Button(L10n.tr("Play"), systemImage: "play.fill") {
              player.playInNamedQueue(
                favIDs, name: L10n.tr("Favourites"), startAt: 0, shuffle: false)
            }
            Divider()
            TrackMenuItems(ids: favIDs)
          }
        }
        ForEach(library.playlists) { playlist in
          let resolvedIDs = library.tracks(playlist.trackIDs).map(\.id)
          sidebarRow(
            .playlist(playlist.id), playlist.name, "music.note.list", badgeCount: resolvedIDs.count
          )
          .contextMenu {
            if !resolvedIDs.isEmpty {
              Button(L10n.tr("Play"), systemImage: "play.fill") {
                player.playInNamedQueue(
                  resolvedIDs, name: playlist.name, startAt: 0, shuffle: false)
              }
              Divider()
            }
            Button(L10n.tr("Rename…"), systemImage: "pencil") {
              renamingPlaylist = playlist
            }
            if !resolvedIDs.isEmpty {
              TrackMenuItems(ids: resolvedIDs)
            }
            Divider()
            Button(L10n.tr("Delete"), systemImage: "trash", role: .destructive) {
              library.deletePlaylist(playlist.id)
            }
          }
        }
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 8)
      .animation(
        TimbreMotion.viewSwitch(reduceMotion: reduceMotion), value: library.playlists.map(\.id))
    }
    .modifier(BottomFadeMaskModifier())
    .navigationSplitViewColumnWidth(
      min: Self.sidebarMinWidth, ideal: Self.sidebarIdealWidth, max: Self.sidebarMaxWidth
    )
    .sheet(item: $renamingPlaylist) { playlist in
      NamePromptSheet(
        title: L10n.tr("Rename Playlist"),
        subtitle: L10n.tr("Choose a new name for this playlist."),
        placeholder: L10n.tr("Playlist name"),
        confirmLabel: L10n.tr("Rename"),
        systemImage: "pencil",
        initialName: playlist.name
      ) { trimmed in
        library.renamePlaylist(playlist.id, to: trimmed)
      }
      .environment(\.languageManager, languageManager)
      .environment(\.locale, languageManager.effectiveLocale)
      .applyTheme(themeManager)
    }
    .sheet(
      isPresented: Binding(
        get: { updateManager.isSheetPresented },
        set: { updateManager.isSheetPresented = $0 }
      )
    ) {
      UpdateSheet()
        .environment(\.updateManager, updateManager)
        .environment(\.languageManager, languageManager)
        .environment(\.locale, languageManager.effectiveLocale)
        .applyTheme(themeManager)
    }
  }

  private func sidebarRow(
    _ item: SidebarItem, _ title: String, _ icon: String, badgeCount: Int? = nil
  ) -> some View {
    SidebarRowButton(
      title: title,
      icon: icon,
      badgeCount: badgeCount,
      isSelected: activeSelection == item
    ) {
      handleSelection(item)
    }
  }

  @ViewBuilder
  private var detail: some View {
    switch activeSelection {
    case .recentlyAdded: RecentlyAddedView()
    case .songs: SongsView()
    case .albums: AlbumsView()
    case .artists: ArtistsView()
    case .genres: GenresView()
    case .playlists: PlaylistsView()
    case .favourites: PlaylistDetailView(ref: .favourites)
    case .playlist(let id): PlaylistDetailView(ref: .user(id))
    case .queues: SongsView()
    case .stats:
      StatsView()
    case .settings:
      SettingsView(isSheet: false)
    }
  }

  @ViewBuilder
  private var panel: some View {
    let closePanel = {
      setSidePanel(nil)
    }
    let activePanel = navigation.sidePanel ?? lastSidePanel
    let isLyrics = isInspectorPresented && activePanel == .lyrics
    let isQueue = isInspectorPresented && activePanel == .queue

    ZStack {
      LyricsView(showsOptionsMenu: isLyrics, onDone: closePanel)
        .opacity(isLyrics ? 1 : 0)
        .offset(x: reduceMotion ? 0 : (isLyrics ? 0 : -TimbreMotion.peerSlideOffset))
        .allowsHitTesting(isLyrics)
        .accessibilityHidden(!isLyrics)

      NavigationStack {
        QueuesView(
          embeddedInInspector: true,
          showsToolbarActions: isQueue,
          onDone: closePanel
        )
        .modifier(SidebarInspectorInlineNavTitleModifier())
      }
      .opacity(isQueue ? 1 : 0)
      .offset(x: reduceMotion ? 0 : (isQueue ? 0 : TimbreMotion.peerSlideOffset))
      .allowsHitTesting(isQueue)
      .accessibilityHidden(!isQueue)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .clipped()
    .modifier(BottomFadeMaskModifier())
    .animation(TimbreMotion.viewSwitch(reduceMotion: reduceMotion), value: activePanel)
  }

  private var dropOverlayBanner: some View {
    ZStack {
      Color.black.opacity(0.24)
      VStack(spacing: 12) {
        Image(systemName: "arrow.down.doc.fill")
          .font(.system(size: 36, weight: .semibold))
          .foregroundStyle(themeManager.accentColor)
        Text(L10n.tr("Drop folders or audio files to add to Timbre"))
          .font(.headline)
          .multilineTextAlignment(.center)
      }
      .padding(.horizontal, 28)
      .padding(.vertical, 22)
      .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
          .strokeBorder(
            themeManager.accentColor.opacity(0.65),
            style: StrokeStyle(lineWidth: 2, dash: [8, 6])
          )
      }
      .shadow(color: .black.opacity(0.22), radius: 20, y: 8)
    }
    .ignoresSafeArea()
    .allowsHitTesting(false)
  }

  private func handleDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
    let validProviders = providers.filter {
      $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
    }
    guard !validProviders.isEmpty else { return false }
    Task { @MainActor in
      var urls: [URL] = []
      for provider in validProviders {
        if let url = await Self.loadDroppedFileURL(from: provider) {
          urls.append(url)
        }
      }
      guard !urls.isEmpty else { return }
      await processDroppedURLs(urls)
    }
    return true
  }

  private func processDroppedURLs(_ urls: [URL]) async {
    var matchedTrackIDs: [String] = []
    var audioURLsToImport: [URL] = []

    for url in urls {
      let scoped = url.startAccessingSecurityScopedResource()
      defer { if scoped { url.stopAccessingSecurityScopedResource() } }

      var isDir: ObjCBool = false
      guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }

      if isDir.boolValue {
        do {
          try await library.addRoot(url: url)
          toastManager.show(
            L10n.tr("Added folder “%@”", url.lastPathComponent),
            systemImage: "folder.badge.plus"
          )
        } catch LibraryError.duplicateRoot {
          toastManager.show(
            L10n.tr("That location is already in your library."),
            systemImage: "folder"
          )
        } catch {
          toastManager.show(
            error.localizedDescription, systemImage: "exclamationmark.triangle.fill")
        }
      } else if FolderScanner.audioExtensions.contains(url.pathExtension.lowercased()) {
        if let existing = findExistingTrack(for: url) {
          matchedTrackIDs.append(existing.id)
        } else {
          audioURLsToImport.append(url)
        }
      }
    }

    var importedTrackIDs: [String] = []
    if !audioURLsToImport.isEmpty {
      if library.appFolderRemoved {
        await library.restoreAppFolder()
      }
      let targetDir = library.defaultLocalSaveDirectory
      let fm = FileManager.default
      try? fm.createDirectory(at: targetDir, withIntermediateDirectories: true)

      var copiedURLs: [URL] = []
      for srcURL in audioURLsToImport {
        let scoped = srcURL.startAccessingSecurityScopedResource()
        defer { if scoped { srcURL.stopAccessingSecurityScopedResource() } }

        let destURL = Self.uniqueDestinationURL(in: targetDir, fileName: srcURL.lastPathComponent)
        do {
          try fm.copyItem(at: srcURL, to: destURL)
          copiedURLs.append(destURL)
        } catch {
          toastManager.show(
            error.localizedDescription, systemImage: "exclamationmark.triangle.fill")
        }
      }

      if !copiedURLs.isEmpty {
        await library.rescan()
        for copiedURL in copiedURLs {
          if let imported = findExistingTrack(for: copiedURL) {
            importedTrackIDs.append(imported.id)
          }
        }
      }
    }

    let playIDs = matchedTrackIDs + importedTrackIDs
    guard !playIDs.isEmpty else { return }
    player.play(playIDs, startAt: 0)
    if !importedTrackIDs.isEmpty {
      toastManager.show(
        L10n.tr("Added and playing %@", L10n.songCount(importedTrackIDs.count)),
        systemImage: "play.circle.fill"
      )
    } else {
      toastManager.show(
        L10n.tr("Playing %@", L10n.songCount(matchedTrackIDs.count)),
        systemImage: "play.circle.fill"
      )
    }
  }

  private func findExistingTrack(for url: URL) -> Track? {
    guard let match = library.containingLocalRoot(for: url) else { return nil }
    let targetRel = LibraryRoot.normalizeFolderPath(match.relativePath)
    return library.tracks.first {
      $0.rootID == match.root.id && LibraryRoot.normalizeFolderPath($0.relativePath) == targetRel
    }
  }

  private static func uniqueDestinationURL(in directory: URL, fileName: String) -> URL {
    let fm = FileManager.default
    let initial = directory.appendingPathComponent(fileName, isDirectory: false)
    guard fm.fileExists(atPath: initial.path) else { return initial }
    let base = initial.deletingPathExtension().lastPathComponent
    let ext = initial.pathExtension
    for index in 1...999 {
      let candidateName = ext.isEmpty ? "\(base)-\(index)" : "\(base)-\(index).\(ext)"
      let candidate = directory.appendingPathComponent(candidateName, isDirectory: false)
      if !fm.fileExists(atPath: candidate.path) {
        return candidate
      }
    }
    return directory.appendingPathComponent("\(UUID().uuidString)-\(fileName)", isDirectory: false)
  }

  private nonisolated static func loadDroppedFileURL(from provider: NSItemProvider) async -> URL? {
    await withCheckedContinuation { continuation in
      provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
        if let url = item as? URL {
          continuation.resume(returning: url)
        } else if let data = item as? Data,
          let url = URL(dataRepresentation: data, relativeTo: nil)
        {
          continuation.resume(returning: url)
        } else if let str = item as? String,
          let url = URL(string: str)
        {
          continuation.resume(returning: url)
        } else {
          continuation.resume(returning: nil)
        }
      }
    }
  }
}

private struct LibrarySectionHeader: View {
  let title: String
  @Binding var isEditing: Bool

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isHovered = false

  private var showAction: Bool { isEditing || isHovered }

  var body: some View {
    HStack(spacing: 6) {
      Text(title)
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
      Spacer(minLength: 0)
    }
    .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
    .overlay(alignment: .trailing) {
      Button {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.14)) {
          isEditing.toggle()
        }
      } label: {
        Text(L10n.tr(isEditing ? "Done" : "Edit"))
          .font(.caption.weight(.medium))
          .padding(.horizontal, 6)
          .padding(.vertical, 2)
      }
      .buttonStyle(SidebarEditActionButtonStyle())
      .opacity(showAction ? 1 : 0)
      .allowsHitTesting(showAction)
      .animation(reduceMotion ? nil : .easeInOut(duration: 0.14), value: showAction)
    }
    .contentShape(Rectangle())
    .onHover { isHovered = $0 }
    .onDisappear { isHovered = false }
  }
}

private struct PlaylistSectionHeader: View {
  let title: String
  let onAdd: () -> Void

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isHovered = false

  var body: some View {
    HStack(spacing: 6) {
      Text(title)
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
      Spacer(minLength: 0)
    }
    .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
    .overlay(alignment: .trailing) {
      Button(action: onAdd) {
        Image(systemName: "plus")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
          .frame(width: 24, height: 24)
          .contentShape(Circle())
      }
      .buttonStyle(SidebarFooterButtonStyle())
      .help(L10n.tr("New Playlist"))
      .accessibilityLabel(L10n.tr("New Playlist"))
      .opacity(isHovered ? 1 : 0)
      .allowsHitTesting(isHovered)
      .animation(reduceMotion ? nil : .easeInOut(duration: 0.14), value: isHovered)
    }
    .contentShape(Rectangle())
    .onHover { isHovered = $0 }
    .onDisappear { isHovered = false }
  }
}

private struct SidebarRowButton: View {
  let title: String
  let icon: String
  var badgeCount: Int? = nil
  let isSelected: Bool
  var isEditing: Bool = false
  var isChecked: Bool = true
  var canToggleCheck: Bool = true
  let action: () -> Void

  @Environment(\.themeManager) private var themeManager
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isHovered = false

  var body: some View {
    Button(action: action) {
      HStack(spacing: 10) {
        if isEditing {
          Image(systemName: isChecked ? "checkmark.square.fill" : "square")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(isChecked ? themeManager.accentColor : Color.secondary)
            .opacity(canToggleCheck ? 1 : 0.45)
            .frame(width: 18, height: 20, alignment: .center)
        }
        Image(systemName: icon)
          .font(.system(size: 16, weight: .regular))
          .foregroundStyle(isSelected ? themeManager.accentColor : Color.primary.opacity(0.82))
          .frame(width: 22, height: 20, alignment: .center)
        Text(title)
          .font(.body)
          .fontWeight(isSelected ? .medium : .regular)
          .foregroundStyle(.primary)
          .lineLimit(1)
        Spacer(minLength: 4)
        if !isEditing, let badgeCount, badgeCount > 0 {
          Text("\(badgeCount)")
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .layoutPriority(1)
        }
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 6)
      .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
      .fixedSize(horizontal: false, vertical: true)
      .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
    .buttonStyle(
      SidebarPillButtonStyle(
        isSelected: isSelected,
        isHovered: isHovered,
        reduceMotion: reduceMotion
      )
    )
    .onHover { isHovered = $0 }
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }
}

private struct SidebarPillButtonStyle: ButtonStyle {
  let isSelected: Bool
  let isHovered: Bool
  let reduceMotion: Bool

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .background(
        backgroundColor(isPressed: configuration.isPressed),
        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
      )
      .animation(
        TimbreMotion.microInteraction(reduceMotion: reduceMotion), value: configuration.isPressed)
  }

  private func backgroundColor(isPressed: Bool) -> Color {
    if isPressed {
      return isSelected ? Color.primary.opacity(0.12) : Color.primary.opacity(0.08)
    }
    if isSelected {
      return Color.primary.opacity(0.08)
    }
    if isHovered {
      return Color.primary.opacity(0.05)
    }
    return .clear
  }
}

private struct SidebarEditActionButtonStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .foregroundStyle(Color.primary.opacity(configuration.isPressed ? 0.85 : 0.55))
  }
}

private struct SidebarFooterButtonStyle: ButtonStyle {
  @State private var isHovered = false

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .background(
        configuration.isPressed
          ? Color.primary.opacity(0.10)
          : (isHovered ? Color.primary.opacity(0.06) : .clear),
        in: Circle()
      )
      .onHover { isHovered = $0 }
  }
}

private struct SidebarPaneModifier: ViewModifier {
  let themeManager: ThemeManager

  func body(content: Content) -> some View {
    let backed = content.background { ThemeBackdropView(role: .sidebar) }
    if let scheme = themeManager.sidebarColorSchemeOverride,
      let fg = themeManager.sidebarPrimaryForegroundColor
    {
      backed
        .foregroundStyle(fg, fg.opacity(0.68))
        .environment(\.colorScheme, scheme)
    } else if let scheme = themeManager.sidebarColorSchemeOverride {
      backed
        .environment(\.colorScheme, scheme)
    } else if let fg = themeManager.sidebarPrimaryForegroundColor {
      backed
        .foregroundStyle(fg, fg.opacity(0.68))
    } else {
      backed
    }
  }
}

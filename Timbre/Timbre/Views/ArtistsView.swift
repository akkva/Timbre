import AppKit
import SwiftUI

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
          return isDescending
            ? (lhs.albumCount > rhs.albumCount) : (lhs.albumCount < rhs.albumCount)
        }
        if lhs.trackCount != rhs.trackCount {
          return isDescending
            ? (lhs.trackCount > rhs.trackCount) : (lhs.trackCount < rhs.trackCount)
        }
        return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
      case .songCount:
        if lhs.trackCount != rhs.trackCount {
          return isDescending
            ? (lhs.trackCount > rhs.trackCount) : (lhs.trackCount < rhs.trackCount)
        }
        if lhs.albumCount != rhs.albumCount {
          return isDescending
            ? (lhs.albumCount > rhs.albumCount) : (lhs.albumCount < rhs.albumCount)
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
  @AppStorage("artistDetailSongSortDirection") private var songSortDirection: SortDirection =
    .ascending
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
    let showArtistStickyHeader =
      (scrollOffset > (stickyThreshold + 12) && canStaySticky) || isTabLockedSticky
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
            ArtistDetailAlbumsRowsContent(
              albums: currentSnapshot.albums,
              availableWidth: availableWidth,
              usesFixedCardSize: usesFixedCardSize,
              rowInsets: Self.rowInsets,
              onSelectAlbum: { album in
                selectedAlbum = album
              }
            )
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
          let wasSticky =
            (scrollOffset > (stickyThreshold + 12) || lockedStickyWhenSwitchingTab)
            && hasScrollSpaceForTarget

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
          indicator.symbolEffect(
            .variableColor.iterative, isActive: showPlayingAnimation && !reduceMotion)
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

private struct ArtistDetailAlbumsRowsContent: View {
  let albums: [LibraryStore.Album]
  let availableWidth: CGFloat
  let usesFixedCardSize: Bool
  let rowInsets: EdgeInsets
  let onSelectAlbum: (LibraryStore.Album) -> Void

  var body: some View {
    let gridColumns = StableCardGridLayout.albums.columns(
      forAvailableWidth: availableWidth,
      usesFixedSize: usesFixedCardSize
    )
    let colCount = max(1, gridColumns.count)
    let cardWidth: CGFloat? =
      usesFixedCardSize
      ? StableCardGridLayout.albums.resolvedCardWidth(forAvailableWidth: availableWidth)
      : nil
    let rowCount = (albums.count + colCount - 1) / colCount

    ForEach(0..<rowCount, id: \.self) { rowIndex in
      let start = rowIndex * colCount
      let end = min(start + colCount, albums.count)
      let rowAlbums = Array(albums[start..<end])
      let rowWidth =
        cardWidth.map { $0 * CGFloat(colCount) + 20 * CGFloat(max(0, colCount - 1)) }
        ?? availableWidth

      AlbumGrid(
        albums: rowAlbums,
        availableWidth: rowWidth,
        centered: false,
        onSelectAlbum: onSelectAlbum
      )
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, rowInsets.leading)
      .padding(.top, rowIndex == 0 ? 4 : 10)
      .padding(.bottom, rowIndex == rowCount - 1 ? 16 : 10)
      .listRowSeparator(.hidden)
      .listRowInsets(EdgeInsets())
      .listRowBackground(Color.clear)
    }
  }
}

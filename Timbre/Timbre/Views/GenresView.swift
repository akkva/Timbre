import AppKit
import SwiftUI

private struct GenreInlineNavTitleModifier: ViewModifier {
  func body(content: Content) -> some View {
    content
  }
}

private struct GenreDetailActivePreferenceKey: PreferenceKey {
  static let defaultValue: Bool = false
  static func reduce(value: inout Bool, nextValue: () -> Bool) {
    value = value || nextValue()
  }
}

struct GenreRoute: Hashable {
  let name: String
}

enum GenreSortField: String, CaseIterable, Identifiable {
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

private struct GenreSummary: Identifiable, Equatable {
  let id: String
  let genre: String
  let displayName: String
  let albumCount: Int
  let trackCount: Int
  let artworkKey: String?
  let subtitleText: String
  let trackIDs: [String]
  let albumIDs: [String]
}

private enum GenreSorter {
  static func sort(
    _ items: [GenreSummary],
    by field: GenreSortField,
    direction: SortDirection
  ) -> [GenreSummary] {
    let isDescending = direction == .descending

    return items.sorted { lhs, rhs in
      switch field {
      case .name:
        let cmp = lhs.displayName.localizedStandardCompare(rhs.displayName)
        if cmp != .orderedSame {
          return isDescending ? (cmp == .orderedDescending) : (cmp == .orderedAscending)
        }
        let rawCmp = lhs.genre.localizedStandardCompare(rhs.genre)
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
  }
}

private struct GenreAccentSpec {
  let fill: Color
  let foreground: Color
}

private enum GenreArtworkPresets {
  static let unifiedSymbol = "tag"

  static func resolvedSpec(for genre: String, accentColor: Color) -> GenreAccentSpec {
    let normalized =
      genre
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
      .lowercased()

    if normalized.isEmpty {
      return GenreAccentSpec(
        fill: Color.primary.opacity(0.08),
        foreground: .secondary
      )
    }

    return GenreAccentSpec(
      fill: accentColor.opacity(0.16),
      foreground: accentColor
    )
  }
}

private struct GenreFlatAccentView: View {
  let spec: GenreAccentSpec
  let iconSize: CGFloat

  var body: some View {
    ZStack {
      spec.fill
      Image(systemName: GenreArtworkPresets.unifiedSymbol)
        .font(.system(size: max(14, iconSize * 0.34), weight: .semibold))
        .foregroundStyle(spec.foreground)
    }
  }
}

private struct GenreArtworkBadge: View {
  let genre: String
  var artworkKey: String? = nil
  var size: CGFloat = 44
  var cornerRadius: CGFloat = 8

  @Environment(\.themeManager) private var themeManager

  var body: some View {
    let spec = GenreArtworkPresets.resolvedSpec(for: genre, accentColor: themeManager.accentColor)

    GenreFlatAccentView(spec: spec, iconSize: size)
      .frame(width: size, height: size)
      .clipShape(Circle())
  }
}

private struct GenreLayoutToggleButton: View {
  @Binding var displayMode: LibraryDisplayMode
  let animation: Animation?

  private var title: String {
    displayMode == .rows ? L10n.tr("Show as Columns") : L10n.tr("Show as Rows")
  }

  var body: some View {
    Button {
      withAnimation(animation) {
        displayMode = (displayMode == .rows) ? .columns : .rows
      }
    } label: {
      Image(systemName: displayMode == .rows ? "list.bullet" : "square.grid.2x2")
    }
    .help(title)
    .accessibilityLabel(title)
  }
}

private struct GenreSortMenu: View {
  @Binding var selection: GenreSortField
  @Binding var direction: SortDirection
  let animation: Animation?

  var body: some View {
    Menu {
      Picker("", selection: $selection) {
        ForEach(GenreSortField.allCases) { field in
          Text(field.localizedTitle).tag(field)
        }
      }
      .labelsHidden()
      .pickerStyle(.inline)

      Divider()

      Picker("", selection: $direction) {
        Text(L10n.tr("Descending")).tag(SortDirection.descending)
        Text(L10n.tr("Ascending")).tag(SortDirection.ascending)
      }
      .labelsHidden()
      .pickerStyle(.inline)
    } label: {
      Image(systemName: "arrow.up.arrow.down")
    }
    .help(L10n.tr("Sort"))
    .accessibilityLabel(L10n.tr("Sort"))
  }
}

private struct GenreBottomFadeMask: View {
  var height: CGFloat = 96

  var body: some View {
    LinearGradient(
      colors: [.clear, Color.black.opacity(0.65)],
      startPoint: .top,
      endPoint: .bottom
    )
    .frame(height: height)
    .mask {
      LinearGradient(
        colors: [.clear, .black],
        startPoint: .top,
        endPoint: .bottom
      )
    }
  }
}

private struct GenreDetailBottomFadeMask: View {
  var height: CGFloat = 128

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

private struct GenrePlayShuffleRow: View {
  let ids: [String]
  let queueName: String
  let alignment: HorizontalAlignment

  @Environment(PlayerController.self) private var player
  @Environment(\.themeManager) private var themeManager

  private var hAlignment: Alignment {
    alignment == .leading ? .leading : .center
  }

  private var isPlayingThisQueue: Bool {
    guard !ids.isEmpty,
      let activeQueue = player.queues.active,
      activeQueue.name == queueName,
      let currentTrackID = player.currentTrack?.id
    else {
      return false
    }
    return player.isPlaying && ids.contains(currentTrackID)
  }

  var body: some View {
    HStack(spacing: 10) {
      Button {
        guard !ids.isEmpty else { return }
        let isActiveQueue =
          player.queues.active?.name == queueName
          && player.currentTrack.map { ids.contains($0.id) } == true
        if player.isPlaying && isActiveQueue {
          player.pause()
        } else if isActiveQueue {
          player.resume()
        } else {
          player.playInNamedQueue(ids, name: queueName, startAt: 0, shuffle: false)
        }
      } label: {
        Label(
          L10n.tr(isPlayingThisQueue ? "Pause" : "Play"),
          systemImage: isPlayingThisQueue ? "pause.fill" : "play.fill"
        )
        .font(.callout.weight(.semibold))
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(themeManager.accentColor, in: Capsule())
        .foregroundStyle(themeManager.prominentAccentForegroundColor)
      }
      .buttonStyle(.plain)
      .disabled(ids.isEmpty)

      Button {
        guard !ids.isEmpty else { return }
        let start = Int.random(in: 0..<ids.count)
        player.playInNamedQueue(ids, name: queueName, startAt: start, shuffle: true)
      } label: {
        Label(L10n.tr("Shuffle"), systemImage: "shuffle")
          .font(.callout.weight(.semibold))
          .padding(.horizontal, 16)
          .padding(.vertical, 8)
          .background(Color.primary.opacity(0.08), in: Capsule())
          .foregroundStyle(.primary)
      }
      .buttonStyle(.plain)
      .disabled(ids.isEmpty)
    }
    .frame(maxWidth: .infinity, alignment: hAlignment)
  }
}

private enum GenreDetailHeaderCollapse {
  static func progress(scrollOffset: CGFloat, start: CGFloat = 60, end: CGFloat = 190) -> CGFloat {
    guard scrollOffset.isFinite, scrollOffset > start else { return 0 }
    return min(1, (scrollOffset - start) / max(1, end - start))
  }
}

private struct GenreStickyHeader<TabContent: View>: View {
  let title: String
  let subtitle: String
  let artworkKey: String?
  let trackIDs: [String]
  let queueName: String
  let progress: CGFloat
  @ViewBuilder let tabContent: () -> TabContent

  @Environment(PlayerController.self) private var player
  @Environment(\.themeManager) private var themeManager

  private var avatarSize: CGFloat {
    36 - 8 * progress
  }

  private var isPlayingThisQueue: Bool {
    guard !trackIDs.isEmpty,
      let activeQueue = player.queues.active,
      activeQueue.name == queueName,
      let currentTrackID = player.currentTrack?.id
    else {
      return false
    }
    return player.isPlaying && trackIDs.contains(currentTrackID)
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 10) {
        GenreArtworkBadge(
          genre: title,
          artworkKey: artworkKey,
          size: avatarSize,
          cornerRadius: 5
        )
        VStack(alignment: .leading, spacing: 1) {
          Text(title)
            .font(.system(size: 15.5 - 1.5 * progress, weight: .semibold))
            .lineLimit(1)
          Text(subtitle)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        Spacer(minLength: 8)
        HStack(spacing: 8) {
          Button {
            guard !trackIDs.isEmpty else { return }
            let isActiveQueue =
              player.queues.active?.name == queueName
              && player.currentTrack.map { trackIDs.contains($0.id) } == true
            if player.isPlaying && isActiveQueue {
              player.pause()
            } else if isActiveQueue {
              player.resume()
            } else {
              player.playInNamedQueue(trackIDs, name: queueName, startAt: 0, shuffle: false)
            }
          } label: {
            Image(systemName: isPlayingThisQueue ? "pause.fill" : "play.fill")
              .font(.subheadline.weight(.semibold))
              .frame(width: 28, height: 28)
              .background(themeManager.accentColor, in: Circle())
              .foregroundStyle(themeManager.prominentAccentForegroundColor)
          }
          .buttonStyle(.plain)
          .disabled(trackIDs.isEmpty)
          .help(L10n.tr(isPlayingThisQueue ? "Pause" : "Play"))
          .accessibilityLabel(L10n.tr(isPlayingThisQueue ? "Pause" : "Play"))

          Button {
            guard !trackIDs.isEmpty else { return }
            let start = Int.random(in: 0..<trackIDs.count)
            player.playInNamedQueue(trackIDs, name: queueName, startAt: start, shuffle: true)
          } label: {
            Image(systemName: "shuffle")
              .font(.subheadline.weight(.semibold))
              .frame(width: 28, height: 28)
              .background(Color.secondary.opacity(0.22), in: Circle())
              .foregroundStyle(.primary)
          }
          .buttonStyle(.plain)
          .disabled(trackIDs.isEmpty)
          .help(L10n.tr("Shuffle"))
          .accessibilityLabel(L10n.tr("Shuffle"))
        }
        .fixedSize()
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 8)

      tabContent()

      Divider().opacity(0.6)
    }
    .background(.bar)
  }
}

struct GenresView: View {
  private static let rowInsets = EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16)
  private static let fullBleedRowInsets = EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0)

  @Environment(LibraryStore.self) private var library
  @Environment(\.themeManager) private var themeManager
  @Environment(\.appNavigation) private var navigation
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @AppStorage("genreLayoutMode") private var layoutMode: LibraryDisplayMode = .rows
  @AppStorage("genreSortField") private var sortField: GenreSortField = .name
  @AppStorage("genreSortDirection") private var sortDirection: SortDirection = .ascending

  @State private var summaries: [GenreSummary] = []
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

  private var searchFieldWidth: CGFloat {
    if availableWidth < 340 { return 76 }
    if availableWidth < 400 { return 96 }
    if availableWidth < 460 { return 116 }
    if availableWidth < 520 { return 136 }
    if availableWidth < 620 { return 150 }
    return 210
  }

  private var filteredSummaries: [GenreSummary] {
    let sorted = GenreSorter.sort(summaries, by: sortField, direction: sortDirection)
    guard isSearchingLocal else { return sorted }
    let q = trimmedQuery
    return sorted.filter { summary in
      summary.displayName.localizedCaseInsensitiveContains(q)
        || summary.genre.localizedCaseInsensitiveContains(q)
    }
  }

  private func currentIndexSignature() -> Int {
    var hasher = Hasher()
    hasher.combine(library.tracks.count)
    hasher.combine(library.albums.count)
    hasher.combine(library.genreSplitSettings.isEnabled)
    hasher.combine(library.genreSplitSettings.separatorsText)
    hasher.combine(library.genreSplitSettings.excludedGenresText)
    for track in library.tracks {
      hasher.combine(track.id)
      hasher.combine(track.genre)
      hasher.combine(track.album)
      hasher.combine(track.artworkKey)
    }
    return hasher.finalize()
  }

  private func buildSummaries() -> [GenreSummary] {
    var tracksByGenre: [String: [String: Track]] = [:]
    var canonicalNameByKey: [String: String] = [:]
    let unknownGenreLabel = L10n.tr("Unknown Genre")
    let settings = library.genreSplitSettings

    for track in library.tracks {
      let rawGenre = track.displayGenre.trimmingCharacters(in: .whitespacesAndNewlines)
      let baseGenre = rawGenre.isEmpty ? unknownGenreLabel : rawGenre
      let splitGenres = GenreSplitter.split(baseGenre, settings: settings)
      let parts = splitGenres.isEmpty ? [baseGenre] : splitGenres

      for part in parts {
        let genre = part.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !genre.isEmpty else { continue }
        let key = genre.folding(
          options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        if canonicalNameByKey[key] == nil {
          canonicalNameByKey[key] = genre
        }
        let canonical = canonicalNameByKey[key] ?? genre
        tracksByGenre[canonical, default: [:]][track.id] = track
      }
    }

    let albumsByID = Dictionary(uniqueKeysWithValues: library.albums.map { ($0.id, $0) })

    return tracksByGenre.map { genre, trackMap in
      let genreTracks = Array(trackMap.values)
      let trackIDSet = Set(trackMap.keys)
      let matchingAlbums = library.albums.filter { album in
        album.trackIDs.contains { trackIDSet.contains($0) }
      }
      let artworkKey =
        matchingAlbums.lazy.compactMap(\.artworkKey).first
        ?? genreTracks.lazy.compactMap(\.artworkKey).first
      let subtitle =
        "\(L10n.albumCount(matchingAlbums.count)) · \(L10n.songCount(genreTracks.count))"

      return GenreSummary(
        id: genre,
        genre: genre,
        displayName: L10n.tr(genre),
        albumCount: matchingAlbums.count,
        trackCount: genreTracks.count,
        artworkKey: artworkKey,
        subtitleText: subtitle,
        trackIDs: genreTracks.map(\.id),
        albumIDs: matchingAlbums.map(\.id).filter { albumsByID[$0] != nil }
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

  private func openGenre(_ genre: String) {
    navigation.sidebarDetailPath.append(GenreRoute(name: genre))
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
        placeholder: L10n.tr("Search"),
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
      toolbarButton(systemImage: "magnifyingglass", title: "Search") {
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
      let currentEditor = (activeField as? NSTextField)?.currentEditor()
      if window.firstResponder === activeField || window.firstResponder === currentEditor {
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
      if let textField = targetView as? NSSearchField,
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
          GenreListRow(
            summary: summary,
            rowInsets: Self.rowInsets,
            showDivider: index < items.count - 1,
            onSelectGenre: openGenre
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
          GenreGrid(
            summaries: items,
            availableWidth: availableWidth,
            centered: true,
            onSelectGenre: openGenre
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
    let reflowAnim = TimbreMotion.gridReflow(reduceMotion: reduceMotion)

    Group {
      if summaries.isEmpty {
        VStack {
          ContentUnavailableView(
            L10n.tr("No Genres Yet"),
            systemImage: "guitars",
            description: Text(L10n.tr("Genres appear once your library has songs."))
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
    .onChange(of: library.tracks.count) { _, _ in
      refreshSummariesIfNeeded()
    }
    .onChange(of: library.albums.count) { _, _ in
      refreshSummariesIfNeeded()
    }
    .onChange(of: library.genreSplitSettings) { _, _ in
      refreshSummariesIfNeeded(force: true)
    }
    .navigationTitle(L10n.tr("Genres"))
    .modifier(GenreInlineNavTitleModifier())
    .toolbar {
      if !summaries.isEmpty {
        ToolbarItem(placement: .primaryAction) {
          GenreLayoutToggleButton(displayMode: $layoutMode, animation: reflowAnim)
        }

        ToolbarItem(placement: .primaryAction) {
          GenreSortMenu(selection: $sortField, direction: $sortDirection, animation: reflowAnim)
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
        isAnySearchVisible: isSearchActive,
        onAppearSync: handleViewAppear,
        onDisappearSync: handleViewDisappear,
        onMonitorStateChange: handleSearchStateChange
      )
    )
    .onAppear {
      lastHandledCurrentPageSearchTrigger = navigation.currentPageSearchFocusTrigger
      refreshSummariesIfNeeded()
    }
    .onChange(of: navigation.currentPageSearchFocusTrigger) { _, trigger in
      guard trigger != lastHandledCurrentPageSearchTrigger else { return }
      lastHandledCurrentPageSearchTrigger = trigger
      let isActiveGenresPage =
        (navigation.sidebarSelection == .genres)
        || (navigation.selectedTab == .library && navigation.librarySection == .genres)
      guard isActiveGenresPage,
        navigation.sidebarDetailPath.isEmpty,
        navigation.libraryPath.isEmpty
      else { return }
      expandSearch()
    }
    .overlay(alignment: .bottom) {
      if navigation.sidebarDetailPath.isEmpty && navigation.libraryPath.isEmpty {
        LinearGradient(
          stops: [
            .init(color: .clear, location: 0.0),
            .init(color: Color(nsColor: .windowBackgroundColor).opacity(0.45), location: 0.55),
            .init(color: Color(nsColor: .windowBackgroundColor).opacity(0.88), location: 1.0),
          ],
          startPoint: .top,
          endPoint: .bottom
        )
        .frame(height: 112)
        .frame(maxWidth: .infinity, alignment: .bottom)
        .ignoresSafeArea(.all, edges: .bottom)
        .allowsHitTesting(false)
      }
    }
  }
}

private struct GenreGrid: View {
  let summaries: [GenreSummary]
  var availableWidth: CGFloat? = nil
  var centered: Bool = false
  let onSelectGenre: (String) -> Void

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
      ForEach(summaries) { summary in
        GenreGridCard(
          summary: summary,
          cardWidth: fixedCardWidth,
          onSelectGenre: onSelectGenre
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
        StableCardGridLayout.albums.shouldAnimateColumnReflow(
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

private struct GenreGridCard: View {
  let summary: GenreSummary
  var cardWidth: CGFloat? = nil
  let onSelectGenre: (String) -> Void

  @State private var isHovered = false

  private var avatarSize: CGFloat {
    let base = cardWidth ?? 96
    return min(max(base * 0.62, 64), 104)
  }

  var body: some View {
    Button {
      onSelectGenre(summary.genre)
    } label: {
      VStack(spacing: 8) {
        GenreArtworkBadge(
          genre: summary.genre,
          artworkKey: summary.artworkKey,
          size: avatarSize,
          cornerRadius: 8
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

private struct GenreListRow: View {
  let summary: GenreSummary
  let rowInsets: EdgeInsets
  let showDivider: Bool
  let onSelectGenre: (String) -> Void

  @State private var isHovered = false

  var body: some View {
    Button {
      onSelectGenre(summary.genre)
    } label: {
      HStack(spacing: 12) {
        GenreArtworkBadge(
          genre: summary.genre,
          artworkKey: summary.artworkKey,
          size: 44,
          cornerRadius: 8
        )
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

// MARK: - Genre Detail

private enum GenreDetailTab: String, CaseIterable {
  case songs
  case albums

  var title: String {
    switch self {
    case .songs: return L10n.tr("Songs")
    case .albums: return L10n.tr("Albums")
    }
  }
}

private struct GenreDetailSnapshot: Equatable {
  let tracks: [Track]
  let albums: [LibraryStore.Album]
  let trackIDs: [String]
  let totalDuration: TimeInterval
  let artworkKey: String?
  let metadataText: String

  static func empty(trackCount: Int = 0, albumCount: Int = 0) -> GenreDetailSnapshot {
    GenreDetailSnapshot(
      tracks: [],
      albums: [],
      trackIDs: [],
      totalDuration: 0,
      artworkKey: nil,
      metadataText:
        "\(L10n.albumCount(albumCount)) · \(L10n.songCount(trackCount)) · \(formatTime(0))"
    )
  }
}

private struct GenreHoverLinkButton: View {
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

private struct GenreTrackRowView: View {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  let track: Track
  let subtitle: String
  let isAlbumLink: Bool
  let rowInsets: EdgeInsets
  let isFavourite: Bool
  let isAvailable: Bool
  let isCurrentTrack: Bool
  let isPlayingCurrentTrack: Bool
  let cursorSyncToken: Int
  let accentColor: Color
  let showDivider: Bool
  let onToggleFavourite: () -> Void
  let onAlbumTap: () -> Void
  let onArtworkTap: () -> Void

  @State private var isHovered = false
  @State private var isArtworkHovered = false

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 12) {
        artworkButton
        VStack(alignment: .leading, spacing: 2) {
          Text(track.title)
            .font(.body.weight(.medium))
            .lineLimit(1)
            .foregroundStyle(isCurrentTrack ? accentColor : .primary)
          if isAlbumLink {
            GenreHoverLinkButton(
              label: subtitle,
              font: .subheadline,
              baseColor: Color(nsColor: .secondaryLabelColor),
              hoverColor: .primary,
              lineLimit: 1,
              syncToken: cursorSyncToken,
              action: onAlbumTap
            )
            .buttonStyle(.borderless)
            .help(subtitle)
          } else {
            Text(subtitle)
              .font(.subheadline)
              .foregroundStyle(.secondary)
              .lineLimit(1)
          }
        }
        Spacer(minLength: 8)
        playingAndFavouriteSlot
        Text(formatTime(track.duration))
          .font(.subheadline.monospacedDigit())
          .foregroundStyle(isCurrentTrack ? accentColor : .secondary)
          .lineLimit(1)
          .fixedSize(horizontal: true, vertical: false)
      }
      .padding(rowInsets)
      .frame(maxWidth: .infinity, alignment: .leading)
      .contentShape(Rectangle())
      .opacity(isAvailable ? 1 : 0.4)
      .background {
        if isHovered {
          Color.primary.opacity(0.045)
            .padding(.horizontal, -24)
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
        TrackMenuItems(ids: [track.id], favouriteID: track.id)
      }

      if showDivider {
        AppDivider(leadingIndent: 72, opacity: 0.12)
          .allowsHitTesting(false)
      }
    }
  }

  private var artworkButton: some View {
    let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
    let content = ArtworkView(artworkKey: track.artworkKey, size: 44, cornerRadius: 6)
      .frame(width: 44, height: 44)
      .overlay {
        if isAvailable && isArtworkHovered {
          ZStack {
            Color.black.opacity(0.45)
            Image(systemName: isPlayingCurrentTrack ? "pause.fill" : "play.fill")
              .font(.system(size: 15, weight: .semibold))
              .foregroundStyle(.white)
          }
          .clipShape(shape)
        }
      }
      .contentShape(shape)

    return Group {
      if isAvailable {
        Button(action: onArtworkTap) {
          content
        }
        .buttonStyle(.plain)
        .help(isPlayingCurrentTrack ? L10n.tr("Pause") : L10n.tr("Play"))
        .accessibilityLabel(isPlayingCurrentTrack ? L10n.tr("Pause") : L10n.tr("Play"))
      } else {
        content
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
  }

  private var playingAndFavouriteSlot: some View {
    let showsHeartSlot = isFavourite || isHovered
    let showsDisplacedIndicator = isCurrentTrack && showsHeartSlot

    return HStack(spacing: 4) {
      playingIndicatorView
        .frame(width: 24, height: 24)
        .opacity(showsDisplacedIndicator ? 1 : 0)
        .offset(x: showsDisplacedIndicator ? 0 : 28)
        .accessibilityHidden(!showsDisplacedIndicator)

      ZStack {
        playingIndicatorView
          .opacity((isCurrentTrack && !showsHeartSlot) ? 1 : 0)
          .accessibilityHidden(!(isCurrentTrack && !showsHeartSlot))

        favouriteButton
          .opacity(showsHeartSlot ? 1 : 0)
          .allowsHitTesting(showsHeartSlot)
          .accessibilityHidden(!showsHeartSlot)
      }
      .frame(width: 24, height: 24)
    }
    .animation(.easeOut(duration: 0.16), value: showsDisplacedIndicator)
    .animation(.easeOut(duration: 0.16), value: showsHeartSlot)
  }

  private var playingIndicatorView: some View {
    let indicator = Image(systemName: isPlayingCurrentTrack ? "waveform" : "pause.fill")
      .font(.system(size: 11, weight: .semibold))
      .foregroundStyle(accentColor)
    return Group {
      indicator.symbolEffect(
        .variableColor.iterative,
        isActive: isPlayingCurrentTrack && !reduceMotion
      )
    }
    .frame(width: 24, height: 24)
    .accessibilityHidden(true)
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

struct GenreDetailView: View {
  private static let rowInsets = EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16)
  private static let fullBleedRowInsets = EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0)

  let genre: String

  @Environment(LibraryStore.self) private var library
  @Environment(PlayerController.self) private var player
  @Environment(\.themeManager) private var themeManager
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  @State private var selectedTab: GenreDetailTab = .songs
  @State private var selectedAlbum: LibraryStore.Album?
  @State private var selectedArtist: String?
  @State private var availableWidth: CGFloat = 0
  @State private var topSafeAreaInset: CGFloat = 0
  @State private var scrollOffset: CGFloat = 0
  @State private var cursorSyncToken: Int = 0
  @State private var snapshot: GenreDetailSnapshot?
  @State private var visibleAlbumLimit: Int = 36
  private static let albumBatchSize = 36
  @State private var isLoadingMoreAlbums: Bool = false
  @State private var lastPaginationAlbumCount: Int = 0
  @State private var tabScrollOffsets: [GenreDetailTab: CGFloat] = [:]
  @State private var lockedStickyWhenSwitchingTab: Bool = false
  @State private var tabSwitchCollapseOffset: CGFloat? = nil
  @State private var isRestoringTabScroll: Bool = false
  @State private var maxScrollableOffset: CGFloat = .greatestFiniteMagnitude

  private var usesWideHero: Bool {
    AppLayout.usesWideDetailHero(forWidth: availableWidth)
  }

  private func buildSnapshot() -> GenreDetailSnapshot {
    let target = genre.folding(
      options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    let unknownGenreLabel = L10n.tr("Unknown Genre")
    let settings = library.genreSplitSettings
    let tracks = library.tracks.filter { track in
      let raw = track.displayGenre.trimmingCharacters(in: .whitespacesAndNewlines)
      let baseGenre = raw.isEmpty ? unknownGenreLabel : raw
      let parts = GenreSplitter.split(baseGenre, settings: settings)
      let candidates = parts.isEmpty ? [baseGenre] : parts
      return candidates.contains { part in
        part.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current) == target
      }
    }
    .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }

    let trackIDSet = Set(tracks.map(\.id))
    let albums = library.albums.filter { album in
      album.trackIDs.contains { trackIDSet.contains($0) }
    }
    .sorted {
      L10n.displayAlbum($0.title).localizedStandardCompare(L10n.displayAlbum($1.title))
        == .orderedAscending
    }

    let trackIDs = tracks.map(\.id)
    let totalDuration = tracks.reduce(0) { $0 + $1.duration }
    let artworkKey =
      albums.lazy.compactMap(\.artworkKey).first
      ?? tracks.lazy.compactMap(\.artworkKey).first
    let metadataText =
      "\(L10n.albumCount(albums.count)) · \(L10n.songCount(tracks.count)) · \(formatTime(totalDuration))"

    return GenreDetailSnapshot(
      tracks: tracks,
      albums: albums,
      trackIDs: trackIDs,
      totalDuration: totalDuration,
      artworkKey: artworkKey,
      metadataText: metadataText
    )
  }

  private func openAlbum(
    titled title: String, fallbackArtist: String? = nil, in albums: [LibraryStore.Album]
  ) {
    let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
    if let matched = albums.first(where: {
      $0.title.compare(trimmed, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    })
      ?? library.albums.first(where: {
        $0.title.compare(trimmed, options: [.caseInsensitive, .diacriticInsensitive])
          == .orderedSame
      })
    {
      selectedAlbum = matched
      return
    }
    if let artist = fallbackArtist?.trimmingCharacters(in: .whitespacesAndNewlines), !artist.isEmpty
    {
      selectedArtist = artist
    }
  }

  private func openArtist(named name: String) {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    selectedArtist = trimmed
  }

  private func refreshSnapshotIfNeeded() {
    let next = buildSnapshot()
    if snapshot != next {
      snapshot = next
    }
    let albumCount = next.albums.count
    if albumCount <= Self.albumBatchSize {
      visibleAlbumLimit = Self.albumBatchSize
      isLoadingMoreAlbums = false
      lastPaginationAlbumCount = 0
    } else if visibleAlbumLimit > albumCount {
      visibleAlbumLimit = albumCount
    }
  }

  private func loadMoreAlbumsIfNeeded(totalCount: Int, force: Bool = false) {
    guard selectedTab == .albums, visibleAlbumLimit < totalCount else { return }
    if !force {
      guard !isLoadingMoreAlbums, lastPaginationAlbumCount != visibleAlbumLimit else { return }
    }
    let nextLimit = min(totalCount, visibleAlbumLimit + Self.albumBatchSize)
    guard nextLimit > visibleAlbumLimit else { return }
    isLoadingMoreAlbums = true
    lastPaginationAlbumCount = nextLimit
    visibleAlbumLimit = nextLimit
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
      if lastPaginationAlbumCount == nextLimit {
        isLoadingMoreAlbums = false
      }
    }
  }

  var body: some View {
    let currentSnapshot = snapshot ?? GenreDetailSnapshot.empty()
    let tracks = currentSnapshot.tracks
    let albums = currentSnapshot.albums
    let trackIDs = currentSnapshot.trackIDs
    let artworkKey = currentSnapshot.artworkKey
    let metadataText = currentSnapshot.metadataText
    let queueName = "Genre: \(genre)"
    let backdropHeight = HeroHeaderBackdropLayout.backdropHeight(
      for: .artist,
      usesWideHero: usesWideHero,
      topSafeAreaInset: topSafeAreaInset
    )
    let stickyThreshold: CGFloat = usesWideHero ? 95 : 165
    let stickyHeaderHeight: CGFloat = 84
    let hasFullStickySpace = maxScrollableOffset > (stickyThreshold + stickyHeaderHeight)
    let canStaySticky = hasFullStickySpace
    let isTabLockedSticky = lockedStickyWhenSwitchingTab && canStaySticky
    let effectiveCollapseOffset: CGFloat =
      isTabLockedSticky
      ? max(scrollOffset, tabSwitchCollapseOffset ?? (stickyThreshold + 130))
      : scrollOffset
    let detailCollapse = GenreDetailHeaderCollapse.progress(scrollOffset: effectiveCollapseOffset)
    let showStickyHeader =
      (scrollOffset > (stickyThreshold + 12) && canStaySticky) || isTabLockedSticky
    let heroOpacity: Double =
      showStickyHeader ? 0 : Double(max(0, min(1, 1 - detailCollapse * 1.35)))

    ZStack(alignment: .top) {
      HeroHeaderBackdrop(
        artworkKey: nil,
        fallbackColor: GenreArtworkPresets.resolvedSpec(
          for: genre,
          accentColor: themeManager.accentColor
        ).fill,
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

      detailList(
        tracks: tracks,
        albums: albums,
        trackIDs: trackIDs,
        artworkKey: artworkKey,
        metadataText: metadataText,
        queueName: queueName,
        showStickyHeader: showStickyHeader,
        heroOpacity: heroOpacity
      )

      GenreStickyHeader(
        title: L10n.tr(genre),
        subtitle: metadataText,
        artworkKey: artworkKey,
        trackIDs: trackIDs,
        queueName: queueName,
        progress: detailCollapse
      ) {
        genreTabBar(hasAlbums: !albums.isEmpty)
          .padding(.horizontal, Self.rowInsets.leading)
          .padding(.bottom, 6)
      }
      .transaction { tx in
        if isTabLockedSticky {
          tx.animation = nil
        }
      }
      .opacity(showStickyHeader ? 1 : 0)
      .offset(y: showStickyHeader ? 0 : -12)
      .allowsHitTesting(showStickyHeader)
      .animation(isTabLockedSticky ? nil : .snappy(duration: 0.2), value: showStickyHeader)
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      Color.clear
        .frame(height: SidebarRootView.floatingPlayerBottomClearance)
        .allowsHitTesting(false)
    }
    .onAppear {
      refreshSnapshotIfNeeded()
    }
    .onChange(of: genre) { _, _ in
      snapshot = nil
      visibleAlbumLimit = Self.albumBatchSize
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
      let stickyThreshold: CGFloat = usesWideHero ? 95 : 165
      let stickyHeaderHeight: CGFloat = 84
      if (newOffset <= max(4, stickyThreshold - 20) && oldOffset > newOffset)
        || maxScrollableOffset <= (stickyThreshold + stickyHeaderHeight)
      {
        lockedStickyWhenSwitchingTab = false
        tabSwitchCollapseOffset = nil
      }
    }
    .onChange(of: library.tracks) { _, _ in
      refreshSnapshotIfNeeded()
    }
    .onChange(of: library.albums) { _, _ in
      refreshSnapshotIfNeeded()
    }
    .onChange(of: library.genreSplitSettings) { _, _ in
      refreshSnapshotIfNeeded()
    }
    .onGeometryChange(for: CGFloat.self) {
      $0.safeAreaInsets.top
    } action: {
      topSafeAreaInset = $0
    }
    .navigationTitle(L10n.tr(genre))
    .modifier(GenreInlineNavTitleModifier())
    .navigationDestination(item: $selectedAlbum) { album in
      AlbumDetailView(album: album)
    }
    .navigationDestination(item: $selectedArtist) { artist in
      ArtistDetailView(artist: artist)
    }
    .preference(key: GenreDetailActivePreferenceKey.self, value: true)
    .overlay(alignment: .bottom) {
      GenreDetailBottomFadeMask(height: 128)
        .allowsHitTesting(false)
    }
  }

  @ViewBuilder
  private func detailList(
    tracks: [Track],
    albums: [LibraryStore.Album],
    trackIDs: [String],
    artworkKey: String?,
    metadataText: String,
    queueName: String,
    showStickyHeader: Bool,
    heroOpacity: Double
  ) -> some View {
    let stickyThreshold: CGFloat = usesWideHero ? 95 : 165
    let stickyHeaderHeight: CGFloat = 84

    ScrollViewReader { scrollProxy in
      List {
        Color.clear
          .frame(height: 0)
          .id("genre-detail-top-anchor")
          .listRowSeparator(.hidden)
          .listRowInsets(EdgeInsets())
          .listRowBackground(Color.clear)

        heroHeader(
          artworkKey: artworkKey,
          metadataText: metadataText,
          trackIDs: trackIDs,
          queueName: queueName
        )
        .opacity(heroOpacity)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)

        if !usesWideHero {
          GenrePlayShuffleRow(
            ids: trackIDs,
            queueName: queueName,
            alignment: .center
          )
          .opacity(showStickyHeader ? 0 : 1)
          .frame(maxWidth: .infinity, alignment: .center)
          .padding(.horizontal, Self.rowInsets.leading)
          .padding(.bottom, 12)
          .listRowSeparator(.hidden)
          .listRowInsets(EdgeInsets())
          .listRowBackground(Color.clear)
        }

        genreTabBar(hasAlbums: !albums.isEmpty)
          .id("genre-detail-tab-anchor")
          .padding(.horizontal, Self.rowInsets.leading)
          .padding(.top, 4)
          .padding(.bottom, 8)
          .listRowSeparator(.hidden)
          .listRowInsets(EdgeInsets())
          .listRowBackground(Color.clear)

        if selectedTab == .albums && !albums.isEmpty {
          let usesFixedCardSize = StableCardGridLayout.usesFixedCardSize(
            availableWidth: availableWidth,
            compactMinimumWidth: StableCardGridLayout.albums.compactMinimumWidth
          )
          let gridColumns = StableCardGridLayout.albums.columns(
            forAvailableWidth: availableWidth,
            usesFixedSize: usesFixedCardSize
          )
          let colCount = max(1, gridColumns.count)
          let cardWidth: CGFloat? =
            usesFixedCardSize
            ? StableCardGridLayout.albums.resolvedCardWidth(forAvailableWidth: availableWidth)
            : nil
          let albumRows = stride(from: 0, to: albums.count, by: colCount).map { start in
            Array(albums[start..<min(start + colCount, albums.count)])
          }

          ForEach(Array(albumRows.enumerated()), id: \.offset) { rowIndex, rowAlbums in
            HStack(alignment: .top, spacing: 20) {
              ForEach(rowAlbums) { album in
                GenreAlbumGridCard(
                  album: album,
                  cardWidth: cardWidth,
                  cursorSyncToken: cursorSyncToken,
                  onSelectAlbum: { selectedAlbum = $0 },
                  onSelectArtist: { artist in openArtist(named: artist) }
                )
              }
              if rowAlbums.count < colCount {
                ForEach(0..<(colCount - rowAlbums.count), id: \.self) { _ in
                  Color.clear
                    .frame(maxWidth: cardWidth ?? .infinity)
                }
              }
            }
            .padding(.horizontal, Self.rowInsets.leading)
            .padding(.top, rowIndex == 0 ? 4 : 10)
            .padding(.bottom, rowIndex == albumRows.count - 1 ? 16 : 10)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
          }
        } else {
          ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
            let albumTitle = track.album.trimmingCharacters(in: .whitespacesAndNewlines)
            let artistName = track.artist.trimmingCharacters(in: .whitespacesAndNewlines)
            let fallbackArtist = artistName.isEmpty ? L10n.tr("Unknown Artist") : artistName
            let subtitleText = albumTitle.isEmpty ? fallbackArtist : L10n.displayAlbum(albumTitle)
            let isFavourite = library.isFavourite(track.id)
            let isCurrentTrack = player.currentTrack?.id == track.id
            let isPlayingCurrentTrack = isCurrentTrack && player.isPlaying

            GenreTrackRowView(
              track: track,
              subtitle: subtitleText,
              isAlbumLink: !albumTitle.isEmpty,
              rowInsets: Self.rowInsets,
              isFavourite: isFavourite,
              isAvailable: library.isAvailable(track),
              isCurrentTrack: isCurrentTrack,
              isPlayingCurrentTrack: isPlayingCurrentTrack,
              cursorSyncToken: cursorSyncToken,
              accentColor: themeManager.accentColor,
              showDivider: index < tracks.count - 1,
              onToggleFavourite: {
                library.toggleFavourite(track.id)
              },
              onAlbumTap: {
                openAlbum(titled: albumTitle, fallbackArtist: fallbackArtist, in: albums)
              },
              onArtworkTap: {
                if isCurrentTrack {
                  player.togglePlayPause()
                } else {
                  player.playInNamedQueue(trackIDs, name: queueName, startAt: index)
                }
              }
            )
            .listRowSeparator(.hidden)
            .listRowInsets(Self.fullBleedRowInsets)
            .listRowBackground(Color.clear)
          }
        }
      }
      .onChange(of: selectedTab) { previousTab, nextTab in
        isLoadingMoreAlbums = false
        lastPaginationAlbumCount = 0
        tabScrollOffsets[previousTab] = scrollOffset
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
            scrollProxy.scrollTo("genre-detail-tab-anchor", anchor: .top)
          } else {
            scrollProxy.scrollTo("genre-detail-top-anchor", anchor: .top)
          }
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
            isRestoringTabScroll = false
          }
        }
      }
      .listStyle(.plain)
      .hiddenScrollBackgroundIfThemed(themeManager)
      .scrollContentBackground(.hidden)
      .modifier(DetailScrollOffsetModifier(scrollOffset: $scrollOffset))
      .onChange(of: scrollOffset) { _, _ in
        cursorSyncToken += 1
      }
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

      .onGeometryChange(for: CGFloat.self) { proxy in
        StableCardGridLayout.availableContentWidth(
          containerWidth: proxy.size.width,
          horizontalPadding: Self.rowInsets.leading
        )
      } action: { newWidth in
        availableWidth = newWidth
      }
    }
  }

  private func genreTabBar(hasAlbums: Bool) -> some View {
    HStack(spacing: 24) {
      ForEach(GenreDetailTab.allCases, id: \.self) { tab in
        if tab == .albums && !hasAlbums {
          EmptyView()
        } else {
          let isSelected = selectedTab == tab
          Button {
            selectedTab = tab
          } label: {
            VStack(spacing: 6) {
              Text(tab.title)
                .font(.headline.weight(isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? .primary : .secondary)
              Capsule()
                .fill(isSelected ? themeManager.accentColor : Color.clear)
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
          GenreArtworkBadge(
            genre: genre,
            artworkKey: artworkKey,
            size: 136,
            cornerRadius: 12
          )
          VStack(alignment: .leading, spacing: 6) {
            Text(L10n.tr(genre))
              .font(.title.bold())
              .lineLimit(2)
            Text(metadataText)
              .font(.subheadline)
              .foregroundStyle(.secondary)
            GenrePlayShuffleRow(ids: trackIDs, queueName: queueName, alignment: .leading)
              .padding(.top, 6)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      } else {
        VStack(spacing: 10) {
          GenreArtworkBadge(
            genre: genre,
            artworkKey: artworkKey,
            size: 120,
            cornerRadius: 12
          )
          Text(L10n.tr(genre))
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

private struct GenreAlbumGrid: View {
  let albums: [LibraryStore.Album]
  var availableWidth: CGFloat? = nil
  var centered: Bool = false
  var cursorSyncToken: Int = 0
  let onSelectAlbum: (LibraryStore.Album) -> Void
  let onSelectArtist: (String) -> Void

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
        GenreAlbumGridCard(
          album: album,
          cardWidth: fixedCardWidth,
          cursorSyncToken: cursorSyncToken,
          onSelectAlbum: onSelectAlbum,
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
        StableCardGridLayout.albums.shouldAnimateColumnReflow(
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

private struct GenreAlbumGridCard: View {
  let album: LibraryStore.Album
  var cardWidth: CGFloat? = nil
  var cursorSyncToken: Int = 0
  let onSelectAlbum: (LibraryStore.Album) -> Void
  let onSelectArtist: (String) -> Void

  @State private var isHovered = false

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Button {
        onSelectAlbum(album)
      } label: {
        ArtworkView(
          artworkKey: album.artworkKey,
          size: cardWidth ?? 150,
          cornerRadius: 8
        )
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)

      VStack(alignment: .leading, spacing: 2) {
        Button {
          onSelectAlbum(album)
        } label: {
          Text(L10n.displayAlbum(album.title))
            .font(.subheadline.weight(.medium))
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)

        GenreHoverLinkButton(
          label: album.artist,
          font: .caption,
          baseColor: Color(nsColor: .secondaryLabelColor),
          hoverColor: .primary,
          lineLimit: 1,
          syncToken: cursorSyncToken,
          action: { onSelectArtist(album.artist) }
        )
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .frame(maxWidth: cardWidth ?? .infinity, alignment: .leading)
    }
    .frame(maxWidth: cardWidth ?? .infinity, alignment: .leading)
    .onHover { hovering in
      withAnimation(TimbreMotion.hoverState(reduceMotion: false)) {
        isHovered = hovering
      }
    }
    .onDisappear {
      isHovered = false
    }
    .overlay {
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .fill(Color.primary.opacity(isHovered ? 0.05 : 0))
        .padding(-6)
        .allowsHitTesting(false)
    }
    .contextMenu { TrackMenuItems(ids: album.trackIDs) }
  }
}

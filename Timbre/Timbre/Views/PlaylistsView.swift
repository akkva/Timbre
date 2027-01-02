import AppKit
import SwiftUI

enum PlaylistRef: Hashable {
  case favourites
  case user(UUID)
}

private enum PlaylistSortDimension: String, CaseIterable, Identifiable {
  case custom = "Custom Order"
  case title = "Title"
  case dateModified = "Date Modified"
  case playCount = "Play Count"

  var id: String { rawValue }

  @MainActor
  var localizedTitle: String { L10n.tr(rawValue) }

  var defaultDescending: Bool {
    switch self {
    case .custom, .title:
      return false
    case .dateModified, .playCount:
      return true
    }
  }

  func sortOrder(descending: Bool) -> TrackSortOrder {
    switch self {
    case .custom:
      return .custom
    case .title:
      return descending ? .nameDescending : .nameAscending
    case .dateModified:
      return .dateModified
    case .playCount:
      return descending ? .mostPlayed : .leastPlayed
    }
  }
}

private struct PlaylistSortMenu: View {
  let currentOrder: TrackSortOrder
  @Binding var descending: Bool
  let onSelectOrder: (TrackSortOrder) -> Void

  private var selectedDimension: PlaylistSortDimension {
    switch currentOrder {
    case .custom:
      return .custom
    case .nameAscending, .nameDescending:
      return .title
    case .dateModified:
      return .dateModified
    case .mostPlayed, .leastPlayed:
      return .playCount
    }
  }

  var body: some View {
    let localized = L10n.tr("Sort")
    Menu {
      ForEach(PlaylistSortDimension.allCases) { dim in
        Toggle(
          dim.localizedTitle,
          isOn: Binding(
            get: { selectedDimension == dim },
            set: { isOn in
              if isOn {
                let nextDescending = dim == .custom ? false : dim.defaultDescending
                descending = nextDescending
                onSelectOrder(dim.sortOrder(descending: nextDescending))
              }
            }
          )
        )
      }

      if selectedDimension != .custom {
        Divider()

        Toggle(
          L10n.tr("Ascending"),
          isOn: Binding(
            get: { !descending },
            set: { isOn in
              if isOn {
                descending = false
                onSelectOrder(selectedDimension.sortOrder(descending: false))
              }
            }
          )
        )

        Toggle(
          L10n.tr("Descending"),
          isOn: Binding(
            get: { descending },
            set: { isOn in
              if isOn {
                descending = true
                onSelectOrder(selectedDimension.sortOrder(descending: true))
              }
            }
          )
        )
      }
    } label: {
      Image(systemName: "arrow.up.arrow.down")
    }
    .help(localized)
    .accessibilityLabel(localized)
  }
}

private struct PlaylistInlineNavTitleModifier: ViewModifier {
  func body(content: Content) -> some View {
    content
  }
}

@MainActor
private enum PlaylistQueuePlaybackHelper {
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

private enum PlaylistCardShadow {
  static let color: Color = .black.opacity(0.1)
  static let radius: CGFloat = 2
  static let x: CGFloat = 0
  static let y: CGFloat = 0
}

@MainActor
private func formatPlaylistSummary(count: Int, duration total: TimeInterval) -> String {
  let songs = L10n.songCount(count)
  guard total > 0 else { return songs }
  let durationText = total >= 60 ? L10n.listeningDuration(total) : formatTime(total)
  return "\(songs) · \(durationText)"
}

struct PlaylistArtworkView: View {
  let tracks: [Track]
  var isFavourites: Bool = false
  var size: CGFloat? = nil
  var cornerRadius: CGFloat = 8
  @Environment(\.themeManager) private var themeManager

  private var artworkKeys: [String] {
    var seen = Set<String>()
    var result: [String] = []
    for track in tracks {
      guard let key = track.artworkKey, seen.insert(key).inserted else { continue }
      result.append(key)
      if result.count == 4 { break }
    }
    return result
  }

  var body: some View {
    let keys = artworkKeys
    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

    Group {
      if keys.count >= 4 {
        VStack(spacing: 1) {
          HStack(spacing: 1) {
            ArtworkView(artworkKey: keys[0], cornerRadius: 0)
            ArtworkView(artworkKey: keys[1], cornerRadius: 0)
          }
          HStack(spacing: 1) {
            ArtworkView(artworkKey: keys[2], cornerRadius: 0)
            ArtworkView(artworkKey: keys[3], cornerRadius: 0)
          }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(shape)
      } else if let first = keys.first {
        ArtworkView(artworkKey: first, size: size, cornerRadius: cornerRadius)
          .clipShape(shape)
      } else {
        placeholderView
          .aspectRatio(1, contentMode: .fit)
          .clipShape(shape)
      }
    }
    .frame(width: size, height: size)
    .overlay(alignment: .bottomLeading) {
      if isFavourites && !keys.isEmpty {
        Image(systemName: "heart.fill")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.pink)
          .padding(6)
          .background(.ultraThinMaterial, in: Circle())
          .padding(8)
          .allowsHitTesting(false)
      }
    }
    .overlay {
      shape
        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        .allowsHitTesting(false)
    }
  }

  @ViewBuilder
  private var placeholderView: some View {
    if isFavourites {
      LinearGradient(
        colors: [Color.pink.opacity(0.85), Color.red.opacity(0.75)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
      )
      .overlay {
        Image(systemName: "heart.fill")
          .font(.system(size: (size ?? 160) * 0.34, weight: .semibold))
          .foregroundStyle(.white)
      }
    } else {
      LinearGradient(
        colors: [themeManager.accentColor.opacity(0.22), themeManager.accentColor.opacity(0.07)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
      )
      .overlay {
        Image(systemName: "music.note.list")
          .font(.system(size: (size ?? 160) * 0.32, weight: .medium))
          .foregroundStyle(themeManager.accentColor)
      }
    }
  }
}

struct PlaylistsView: View {
  @Environment(LibraryStore.self) private var library
  @Environment(PlayerController.self) private var player
  @Environment(PlayHistoryStore.self) private var history
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.languageManager) private var languageManager
  @Environment(\.themeManager) private var themeManager
  @State private var showNew = false
  @State private var renaming: Playlist?
  @State private var availableWidth: CGFloat = 0

  private var usesFixedCardSize: Bool {
    StableCardGridLayout.usesFixedCardSize(
      availableWidth: availableWidth,
      compactMinimumWidth: StableCardGridLayout.playlists.compactMinimumWidth
    )
  }

  var body: some View {
    let favTracks = library.orderedFavourites(history: history)
    let gridColumns = StableCardGridLayout.playlists.columns(
      forAvailableWidth: availableWidth,
      usesFixedSize: usesFixedCardSize
    )
    let fixedCardWidth: CGFloat? =
      usesFixedCardSize
      ? StableCardGridLayout.playlists.resolvedCardWidth(forAvailableWidth: availableWidth)
      : nil
    let fixedGridWidth: CGFloat? =
      usesFixedCardSize
      ? StableCardGridLayout.playlists.resolvedGridWidth(forAvailableWidth: availableWidth)
      : nil
    ScrollView {
      LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 22) {
        let favTitle = L10n.tr("Favourites")
        let favIDs = favTracks.map(\.id)
        PlaylistGridCard(
          ref: .favourites,
          title: favTitle,
          tracks: favTracks,
          isFavourites: true,
          artworkSize: fixedCardWidth,
          onPlay: {
            PlaylistQueuePlaybackHelper.togglePlayPauseOrStart(
              player: player,
              ids: favIDs,
              queueName: favTitle
            )
          },
          onShuffle: {
            guard !favIDs.isEmpty else { return }
            player.playInNamedQueue(
              favIDs, name: favTitle, startAt: Int.random(in: 0..<favIDs.count), shuffle: true)
          }
        )

        ForEach(library.playlists) { playlist in
          let playlistTracks = library.tracks(playlist.trackIDs)
          let resolvedIDs = playlistTracks.map(\.id)
          PlaylistGridCard(
            ref: .user(playlist.id),
            title: playlist.name,
            tracks: playlistTracks,
            isFavourites: false,
            artworkSize: fixedCardWidth,
            onPlay: {
              PlaylistQueuePlaybackHelper.togglePlayPauseOrStart(
                player: player,
                ids: resolvedIDs,
                queueName: playlist.name
              )
            },
            onShuffle: {
              guard !resolvedIDs.isEmpty else { return }
              player.playInNamedQueue(
                resolvedIDs,
                name: playlist.name,
                startAt: Int.random(in: 0..<resolvedIDs.count),
                shuffle: true
              )
            },
            onRename: {
              renaming = playlist
            },
            onDelete: {
              library.deletePlaylist(playlist.id)
            }
          )
        }

        if library.playlists.isEmpty {
          NewPlaylistGridCard(artworkSize: fixedCardWidth) {
            showNew = true
          }
        }
      }
      .frame(maxWidth: fixedGridWidth ?? .infinity, alignment: .leading)
      .frame(maxWidth: .infinity, alignment: .center)
      .padding(.horizontal, 20)
      .padding(.vertical, 14)
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      Color.clear
        .frame(height: SidebarRootView.floatingPlayerBottomClearance)
        .allowsHitTesting(false)
    }
    .overlay(alignment: .bottom) {
      PlaylistBottomFadeMask(height: 96)
        .allowsHitTesting(false)
    }
    .onGeometryChange(for: CGFloat.self) { proxy in
      StableCardGridLayout.availableContentWidth(
        containerWidth: proxy.size.width,
        horizontalPadding: 20
      )
    } action: { newWidth in
      var transaction = Transaction()
      transaction.animation =
        StableCardGridLayout.playlists.shouldAnimateColumnReflow(
          previousAvailableWidth: availableWidth,
          newAvailableWidth: newWidth,
          usesFixedSize: usesFixedCardSize
        ) ? TimbreMotion.gridReflow(reduceMotion: reduceMotion) : nil
      withTransaction(transaction) {
        availableWidth = newWidth
      }
    }
    .navigationTitle(L10n.tr("Playlists"))
    .modifier(PlaylistInlineNavTitleModifier())
    .navigationDestination(for: PlaylistRef.self) { PlaylistDetailView(ref: $0) }
    .toolbar {
      Button(L10n.tr("New Playlist"), systemImage: "plus") {
        showNew = true
      }
      .help(L10n.tr("New Playlist"))
    }
    .sheet(isPresented: $showNew) {
      NamePromptSheet(
        title: L10n.tr("New Playlist"),
        subtitle: L10n.tr("Give your playlist a name."),
        placeholder: L10n.tr("Playlist name"),
        confirmLabel: L10n.tr("Create"),
        systemImage: "music.note.list"
      ) { trimmed in
        library.createPlaylist(name: trimmed)
      }
      .environment(\.languageManager, languageManager)
      .environment(\.locale, languageManager.effectiveLocale)
      .applyTheme(themeManager)
    }
    .sheet(item: $renaming) { playlist in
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
  }
}

private struct PlaylistGridCard: View {
  let ref: PlaylistRef
  let title: String
  let tracks: [Track]
  let isFavourites: Bool
  var artworkSize: CGFloat? = nil
  let onPlay: () -> Void
  let onShuffle: () -> Void
  var onRename: (() -> Void)? = nil
  var onDelete: (() -> Void)? = nil

  @Environment(PlayerController.self) private var player
  @Environment(\.themeManager) private var themeManager
  @State private var isHovered = false

  private var trackIDs: [String] { tracks.map(\.id) }
  private var totalDuration: TimeInterval { tracks.reduce(0) { $0 + $1.duration } }

  private var isPlayingThisPlaylist: Bool {
    PlaylistQueuePlaybackHelper.isPlayingQueue(
      player: player,
      ids: trackIDs,
      queueName: title
    )
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)

    VStack(alignment: .leading, spacing: 8) {
      ZStack(alignment: .bottomTrailing) {
        NavigationLink(value: ref) {
          PlaylistArtworkView(tracks: tracks, isFavourites: isFavourites, cornerRadius: 8)
            .shadow(
              color: PlaylistCardShadow.color,
              radius: PlaylistCardShadow.radius,
              x: PlaylistCardShadow.x,
              y: PlaylistCardShadow.y
            )
            .contentShape(shape)
        }
        .buttonStyle(.plain)

        if !tracks.isEmpty {
          let isButtonVisible = isHovered || isPlayingThisPlaylist
          Button(action: onPlay) {
            Image(systemName: isPlayingThisPlaylist ? "pause.fill" : "play.fill")
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(.white)
              .frame(width: 36, height: 36)
              .background(themeManager.accentColor, in: Circle())
              .shadow(color: .black.opacity(0.24), radius: 6, y: 2)
          }
          .buttonStyle(.borderless)
          .help(L10n.tr(isPlayingThisPlaylist ? "Pause" : "Play"))
          .accessibilityLabel(L10n.tr(isPlayingThisPlaylist ? "Pause" : "Play"))
          .padding(10)
          .opacity(isButtonVisible ? 1 : 0)
          .allowsHitTesting(isButtonVisible)
        }
      }

      HStack(alignment: .top, spacing: 4) {
        NavigationLink(value: ref) {
          VStack(alignment: .leading, spacing: 2) {
            Text(title)
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(.primary)
              .lineLimit(1)
            Text(formatPlaylistSummary(count: tracks.count, duration: totalDuration))
              .font(.footnote)
              .foregroundStyle(.secondary)
              .lineLimit(1)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)

        if onRename != nil || onDelete != nil {
          Menu {
            cardMenuItems
          } label: {
            Image(systemName: "ellipsis")
              .font(.subheadline.weight(.medium))
              .foregroundStyle(.secondary)
              .frame(width: 26, height: 26)
              .background(
                isHovered ? Color.primary.opacity(0.06) : .clear,
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
              )
              .contentShape(Rectangle())
          }
          .buttonStyle(.borderless)
          .accessibilityLabel(L10n.tr("More"))
        }
      }
    }
    .frame(maxWidth: artworkSize, alignment: .leading)
    .geometryGroup()
    .onHover { isHovered = $0 }
    .contextMenu { cardMenuItems }
  }

  @ViewBuilder
  private var cardMenuItems: some View {
    if !trackIDs.isEmpty {
      Button(
        L10n.tr(isPlayingThisPlaylist ? "Pause" : "Play"),
        systemImage: isPlayingThisPlaylist ? "pause.fill" : "play.fill",
        action: onPlay
      )
      Button(L10n.tr("Shuffle"), systemImage: "shuffle", action: onShuffle)
      Divider()
    }
    if let onRename {
      Button(L10n.tr("Rename…"), systemImage: "pencil", action: onRename)
    }
    if !trackIDs.isEmpty {
      TrackMenuItems(ids: trackIDs)
    }
    if let onDelete {
      Divider()
      Button(L10n.tr("Delete"), systemImage: "trash", role: .destructive, action: onDelete)
    }
  }
}

private struct NewPlaylistGridCard: View {
  var artworkSize: CGFloat? = nil
  let action: () -> Void
  @Environment(\.themeManager) private var themeManager
  @State private var isHovered = false

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)

    Button(action: action) {
      VStack(alignment: .leading, spacing: 8) {
        shape
          .fill(isHovered ? themeManager.accentColor.opacity(0.10) : Color.primary.opacity(0.04))
          .aspectRatio(1, contentMode: .fit)
          .overlay {
            shape
              .strokeBorder(
                isHovered ? themeManager.accentColor.opacity(0.55) : Color.primary.opacity(0.16),
                style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])
              )
          }
          .overlay {
            Image(systemName: "plus")
              .font(.system(size: 32, weight: .medium))
              .foregroundStyle(isHovered ? themeManager.accentColor : .secondary)
          }

        VStack(alignment: .leading, spacing: 2) {
          Text(L10n.tr("New Playlist"))
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
            .lineLimit(1)
          Text(L10n.tr("Enter a name for the playlist."))
            .font(.footnote)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .frame(maxWidth: artworkSize, alignment: .leading)
      .geometryGroup()
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { isHovered = $0 }
  }
}

private struct PlaylistDetailSheetsModifier: ViewModifier {
  let ref: PlaylistRef
  let playlistID: UUID?
  let title: String
  let tracks: [Track]
  @Binding var showAddSongs: Bool
  @Binding var showRenameSheet: Bool
  @Binding var showCreatePlaylistAndAddSheet: Bool
  @Binding var confirmDelete: Bool
  @Binding var isSelecting: Bool
  @Binding var selectedTrackIDs: Set<String>
  @Binding var batchEditTarget: BatchEditTarget?
  let onDeleteConfirmed: () -> Void

  @Environment(LibraryStore.self) private var library
  @Environment(\.languageManager) private var languageManager
  @Environment(\.themeManager) private var themeManager

  func body(content: Content) -> some View {
    content
      .sheet(item: $batchEditTarget) { target in
        BatchEditSheet(trackIDs: target.trackIDs, library: library) {
          isSelecting = false
          selectedTrackIDs.removeAll()
        }
        .environment(library)
        .environment(\.languageManager, languageManager)
        .environment(\.locale, languageManager.effectiveLocale)
        .applyTheme(themeManager)
      }
      .sheet(isPresented: $showCreatePlaylistAndAddSheet) {
        createPlaylistAndAddSheetView
          .environment(\.languageManager, languageManager)
          .environment(\.locale, languageManager.effectiveLocale)
          .applyTheme(themeManager)
      }
      .sheet(isPresented: $showRenameSheet) {
        NamePromptSheet(
          title: L10n.tr("Rename Playlist"),
          subtitle: L10n.tr("Choose a new name for this playlist."),
          placeholder: L10n.tr("Playlist name"),
          confirmLabel: L10n.tr("Rename"),
          systemImage: "pencil",
          initialName: title
        ) { trimmed in
          if let playlistID {
            library.renamePlaylist(playlistID, to: trimmed)
          }
        }
        .environment(\.languageManager, languageManager)
        .environment(\.locale, languageManager.effectiveLocale)
        .applyTheme(themeManager)
      }
      .confirmationDialog(
        L10n.tr("Delete “%@”?", title),
        isPresented: $confirmDelete,
        titleVisibility: .visible
      ) {
        Button(L10n.tr("Delete Playlist"), role: .destructive) {
          if let playlistID {
            library.deletePlaylist(playlistID)
            onDeleteConfirmed()
          }
        }
        Button(L10n.tr("Cancel"), role: .cancel) {}
      } message: {
        Text(L10n.tr("This playlist will be removed. Your songs stay in your library."))
      }
      .sheet(isPresented: $showAddSongs) {
        if let playlistID {
          AddSongsToPlaylistSheet(playlistID: playlistID, library: library)
            .environment(library)
            .environment(\.languageManager, languageManager)
            .environment(\.locale, languageManager.effectiveLocale)
            .applyTheme(themeManager)
        }
      }
  }

  private var createPlaylistAndAddSheetView: some View {
    let selectedSet = selectedTrackIDs
    let idsToAdd: [String] = tracks.compactMap { track in
      selectedSet.contains(track.id) ? track.id : nil
    }
    return NamePromptSheet(
      title: L10n.tr("New Playlist"),
      subtitle: L10n.tr("Give your playlist a name."),
      placeholder: L10n.tr("Playlist name"),
      confirmLabel: L10n.tr("Create"),
      systemImage: "music.note.list"
    ) { trimmed in
      let createdID = library.createPlaylist(name: trimmed)
      if !idsToAdd.isEmpty {
        library.add(idsToAdd, toPlaylist: createdID)
      }
      isSelecting = false
      selectedTrackIDs.removeAll()
    }
  }
}

private struct PlaylistDetailTrackRowView: View {
  let track: Track
  let index: Int
  let scopeID: String
  let artistSubtitle: String
  var albumSubtitle: String? = nil
  let rowInsets: EdgeInsets
  let isAvailable: Bool
  let isSelecting: Bool
  let isSelected: Bool
  let cursorSyncToken: Int
  let accentColor: Color
  let showDivider: Bool
  let dividerIndent: CGFloat
  let removeHelp: String
  let onArtworkTap: () -> Void
  let onArtistTap: () -> Void
  let onAlbumTap: (() -> Void)?
  let onToggleSelect: () -> Void
  let onMove: (Int, Int) -> Void
  let onRemove: () -> Void

  @State private var isHovered = false
  @State private var isDropTargeted = false

  private var dragPayload: String {
    "\(scopeID):\(index)"
  }

  var body: some View {
    Group {
      if isSelecting {
        Button(action: onToggleSelect) {
          rowBody
        }
        .buttonStyle(.plain)
      } else {
        rowBody
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .dropDestination(for: String.self) { items, _ in
      guard let first = items.first,
        let sourceIndex = ReorderableTrackRow.parseSourceIndex(first, scopeID: scopeID),
        sourceIndex != index
      else {
        return false
      }
      let destinationIndex = sourceIndex < index ? index + 1 : index
      withAnimation(.snappy(duration: 0.22)) {
        onMove(sourceIndex, destinationIndex)
      }
      return true
    } isTargeted: { targeted in
      isDropTargeted = targeted
    }
  }

  private var rowBody: some View {
    HStack(spacing: 8) {
      HStack(spacing: 10) {
        if isSelecting {
          Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
            .font(.title3)
            .foregroundStyle(isSelected ? accentColor : Color.secondary)
        }
        TrackRow(
          track: track,
          subtitle: artistSubtitle,
          subtitleAlbumLabel: albumSubtitle,
          isAvailable: isAvailable,
          onArtistTap: isSelecting ? nil : onArtistTap,
          onAlbumTap: isSelecting ? nil : onAlbumTap,
          onArtworkTap: isSelecting ? nil : onArtworkTap,
          isRowHovered: isHovered,
          showsHoverPlayButton: !isSelecting && isAvailable,
          cursorSyncToken: cursorSyncToken
        )
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .contentShape(Rectangle())

      if !isSelecting {
        Button(action: onRemove) {
          Image(systemName: "minus.circle")
            .font(.subheadline)
            .foregroundStyle(Color.secondary)
            .frame(width: 24, height: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(removeHelp)
        .accessibilityLabel(removeHelp)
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
  }
}

struct PlaylistDetailView: View {
  private static let rowInsets = EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16)
  private static let fullBleedRowInsets = EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0)

  let ref: PlaylistRef
  @Environment(LibraryStore.self) private var library
  @Environment(PlayerController.self) private var player
  @Environment(PlayHistoryStore.self) private var history
  @Environment(\.appNavigation) private var navigation
  @Environment(\.dismiss) private var dismiss
  @Environment(\.languageManager) private var languageManager
  @Environment(\.themeManager) private var themeManager
  @Environment(\.toastManager) private var toastManager
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  @State private var showAddSongs = false
  @State private var showRenameSheet = false
  @State private var showCreatePlaylistAndAddSheet = false
  @State private var confirmDelete = false
  @State private var isSelecting = false
  @State private var selectedTrackIDs: Set<String> = []
  @State private var batchEditTarget: BatchEditTarget?
  @State private var availableWidth: CGFloat = 0
  @State private var topSafeAreaInset: CGFloat = 0
  @State private var scrollOffset: CGFloat = 0
  @State private var sortDescending: Bool = false
  @State private var cursorSyncToken = 0

  private var isFavourites: Bool {
    if case .favourites = ref { return true }
    return false
  }

  private var playlistID: UUID? {
    if case .user(let id) = ref { return id }
    return nil
  }

  private var title: String {
    switch ref {
    case .favourites: L10n.tr("Favourites")
    case .user(let id): library.playlists.first { $0.id == id }?.name ?? L10n.tr("Playlist")
    }
  }

  private var tracks: [Track] {
    switch ref {
    case .favourites: library.orderedFavourites(history: history)
    case .user(let id): library.tracks(library.playlists.first { $0.id == id }?.trackIDs ?? [])
    }
  }

  private var currentSortOrder: TrackSortOrder {
    switch ref {
    case .favourites: library.favouritesSortOrder
    case .user(let id): library.playlists.first { $0.id == id }?.sortOrder ?? .custom
    }
  }

  private var usesWideHero: Bool {
    AppLayout.usesWideDetailHero(forWidth: availableWidth)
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

  var body: some View {
    let tracks = self.tracks
    let trackIDs = tracks.map(\.id)
    let totalDuration = tracks.reduce(0) { $0 + $1.duration }
    let heroArtworkKey = tracks.lazy.compactMap(\.artworkKey).first
    let heroFallbackColor = isFavourites ? Color.pink : themeManager.accentColor
    let backdropHeight = HeroHeaderBackdropLayout.backdropHeight(
      for: .playlist,
      usesWideHero: usesWideHero,
      topSafeAreaInset: topSafeAreaInset
    )
    let rowDividerIndent: CGFloat = isSelecting ? 104 : 72

    ZStack(alignment: .top) {
      HeroHeaderBackdrop(
        artworkKey: heroArtworkKey,
        fallbackColor: heroFallbackColor,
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

      playlistListContent(
        tracks: tracks,
        trackIDs: trackIDs,
        totalDuration: totalDuration,
        rowDividerIndent: rowDividerIndent
      )
    }
    .onGeometryChange(for: CGFloat.self) {
      $0.safeAreaInsets.top
    } action: {
      topSafeAreaInset = $0
    }
    .navigationTitle(title)
    .modifier(PlaylistInlineNavTitleModifier())
    .task(id: ref) {
      let ids = tracks.map(\.id)
      if !ids.isEmpty {
        player.syncNamedQueue(ids, name: title)
      }
    }
    .onChange(of: tracks.map(\.id)) { _, ids in
      if !ids.isEmpty {
        player.syncNamedQueue(ids, name: title)
      }
    }
    .onChange(of: ref) { _, _ in
      showAddSongs = false
      showRenameSheet = false
      showCreatePlaylistAndAddSheet = false
      confirmDelete = false
      isSelecting = false
      selectedTrackIDs.removeAll()
      sortDescending = false
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if isSelecting {
        batchSelectionInset(tracks: tracks)
      } else {
        Color.clear
          .frame(height: SidebarRootView.floatingPlayerBottomClearance)
          .allowsHitTesting(false)
      }
    }
    .overlay(alignment: .bottom) {
      PlaylistBottomFadeMask(height: 96)
        .allowsHitTesting(false)
    }
    .toolbar {
      ToolbarItemGroup(placement: .automatic) {
        detailTrailingToolbarItems(tracks: tracks, trackIDs: trackIDs)
      }
    }
    .modifier(
      PlaylistDetailSheetsModifier(
        ref: ref,
        playlistID: playlistID,
        title: title,
        tracks: tracks,
        showAddSongs: $showAddSongs,
        showRenameSheet: $showRenameSheet,
        showCreatePlaylistAndAddSheet: $showCreatePlaylistAndAddSheet,
        confirmDelete: $confirmDelete,
        isSelecting: $isSelecting,
        selectedTrackIDs: $selectedTrackIDs,
        batchEditTarget: $batchEditTarget,
        onDeleteConfirmed: { dismiss() }
      )
    )
  }

  @ViewBuilder
  private func playlistListContent(
    tracks: [Track],
    trackIDs: [String],
    totalDuration: TimeInterval,
    rowDividerIndent: CGFloat
  ) -> some View {
    List {
      heroHeader(tracks: tracks, trackIDs: trackIDs, totalDuration: totalDuration)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)

      playlistContentRows(
        tracks: tracks,
        trackIDs: trackIDs,
        rowDividerIndent: rowDividerIndent
      )
    }
    .listStyle(.plain)
    .hiddenScrollBackgroundIfThemed(themeManager)
    .scrollContentBackground(.hidden)
    .modifier(DetailScrollOffsetModifier(scrollOffset: $scrollOffset))
    .onChange(of: scrollOffset) { _, _ in
      cursorSyncToken += 1
    }
    .onGeometryChange(for: CGFloat.self) {
      $0.size.width
    } action: {
      availableWidth = $0
    }
  }

  @ViewBuilder
  private func playlistContentRows(
    tracks: [Track],
    trackIDs: [String],
    rowDividerIndent: CGFloat
  ) -> some View {
    if tracks.isEmpty {
      emptyStateView
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
    } else if case .user(let id) = ref {
      ForEach(Array(tracks.enumerated()), id: \.offset) { index, track in
        playlistTrackRow(
          track: track,
          index: index,
          playlistID: id,
          totalCount: tracks.count,
          trackIDs: trackIDs,
          rowDividerIndent: rowDividerIndent
        )
      }
      .onDelete { removePlaylistOffsets($0, playlistID: id) }
      .onMove { source, destination in
        library.movePlaylistTracks(id, from: source, to: destination)
      }
    } else {
      ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
        favouriteTrackRow(
          track: track,
          index: index,
          totalCount: tracks.count,
          trackIDs: trackIDs,
          rowDividerIndent: rowDividerIndent
        )
      }
      .onMove { source, destination in
        library.moveFavourites(currentTrackIDs: trackIDs, from: source, to: destination)
      }
    }
  }

  @ViewBuilder
  private func batchSelectionInset(tracks: [Track]) -> some View {
    let selectableIDs: [String] = tracks.map(\.id)
    let uniqueSelectableCount: Int = Set(selectableIDs).count
    let allSelected: Bool =
      uniqueSelectableCount > 0 && selectableIDs.allSatisfy { selectedTrackIDs.contains($0) }
    BatchSelectionBottomBar(
      selectedCount: selectedTrackIDs.count,
      totalCount: uniqueSelectableCount,
      playlists: library.playlists,
      onToggleSelectAll: {
        if allSelected {
          selectedTrackIDs.removeAll()
        } else {
          selectedTrackIDs = Set(selectableIDs)
        }
      },
      onAddToFavourites: {
        let ordered = selectableIDs.filter { selectedTrackIDs.contains($0) }
        guard !ordered.isEmpty else { return }
        for id in ordered {
          if !library.isFavourite(id) {
            library.toggleFavourite(id)
          }
        }
        isSelecting = false
        selectedTrackIDs.removeAll()
      },
      onAddToPlaylist: { targetPlaylistID in
        let ordered = selectableIDs.filter { selectedTrackIDs.contains($0) }
        guard !ordered.isEmpty else { return }
        library.add(ordered, toPlaylist: targetPlaylistID)
        isSelecting = false
        selectedTrackIDs.removeAll()
      },
      onCreatePlaylistAndAdd: {
        showCreatePlaylistAndAddSheet = true
      },
      onDelete: {
        switch ref {
        case .favourites:
          let ordered = selectableIDs.filter { selectedTrackIDs.contains($0) }
          guard !ordered.isEmpty else { return }
          for id in ordered where library.isFavourite(id) {
            library.toggleFavourite(id)
          }
        case .user(let id):
          var offsets = IndexSet()
          for (idx, track) in tracks.enumerated() where selectedTrackIDs.contains(track.id) {
            offsets.insert(idx)
          }
          if !offsets.isEmpty {
            removePlaylistOffsets(offsets, playlistID: id)
          }
        }
        isSelecting = false
        selectedTrackIDs.removeAll()
      },
      onDone: {
        isSelecting = false
        selectedTrackIDs.removeAll()
      }
    )
  }

  @ViewBuilder
  private func playlistTrackRow(
    track: Track,
    index: Int,
    playlistID: UUID,
    totalCount: Int,
    trackIDs: [String],
    rowDividerIndent: CGFloat
  ) -> some View {
    let artistText = L10n.displayArtist(track.artist)
    let trimmedAlbum = track.album.trimmingCharacters(in: .whitespacesAndNewlines)
    let albumText: String? = trimmedAlbum.isEmpty ? nil : L10n.displayAlbum(trimmedAlbum)
    let matchedAlbum = resolvedAlbum(for: track)
    let isCurrentTrack = player.currentTrack?.id == track.id

    PlaylistDetailTrackRowView(
      track: track,
      index: index,
      scopeID: "playlist-\(playlistID.uuidString)",
      artistSubtitle: artistText,
      albumSubtitle: albumText,
      rowInsets: Self.rowInsets,
      isAvailable: library.isAvailable(track),
      isSelecting: isSelecting,
      isSelected: selectedTrackIDs.contains(track.id),
      cursorSyncToken: cursorSyncToken,
      accentColor: themeManager.accentColor,
      showDivider: index < totalCount - 1,
      dividerIndent: rowDividerIndent,
      removeHelp: L10n.tr("Remove from Playlist"),
      onArtworkTap: {
        if isCurrentTrack {
          player.togglePlayPause()
        } else {
          player.playInNamedQueue(trackIDs, name: title, startAt: index)
        }
      },
      onArtistTap: {
        navigation.navigateToArtist(track.artist)
      },
      onAlbumTap: matchedAlbum.map { album in
        { navigation.navigateToAlbum(album) }
      },
      onToggleSelect: {
        toggleTrackSelection(track.id)
      },
      onMove: { from, to in
        library.movePlaylistTracks(playlistID, from: IndexSet(integer: from), to: to)
      },
      onRemove: {
        removePlaylistOffsets(IndexSet(integer: index), playlistID: playlistID)
      }
    )
    .listRowSeparator(.hidden)
    .listRowInsets(Self.fullBleedRowInsets)
    .listRowBackground(Color.clear)
    .contextMenu {
      if !isSelecting {
        TrackMenuItems(ids: [track.id], favouriteID: track.id)
        Divider()
        Button(L10n.tr("Remove from Playlist"), systemImage: "minus.circle", role: .destructive) {
          removePlaylistOffsets(IndexSet(integer: index), playlistID: playlistID)
        }
      }
    }
  }

  @ViewBuilder
  private func favouriteTrackRow(
    track: Track,
    index: Int,
    totalCount: Int,
    trackIDs: [String],
    rowDividerIndent: CGFloat
  ) -> some View {
    let artistText = L10n.displayArtist(track.artist)
    let trimmedAlbum = track.album.trimmingCharacters(in: .whitespacesAndNewlines)
    let albumText: String? = trimmedAlbum.isEmpty ? nil : L10n.displayAlbum(trimmedAlbum)
    let matchedAlbum = resolvedAlbum(for: track)
    let isCurrentTrack = player.currentTrack?.id == track.id

    PlaylistDetailTrackRowView(
      track: track,
      index: index,
      scopeID: "favourites",
      artistSubtitle: artistText,
      albumSubtitle: albumText,
      rowInsets: Self.rowInsets,
      isAvailable: library.isAvailable(track),
      isSelecting: isSelecting,
      isSelected: selectedTrackIDs.contains(track.id),
      cursorSyncToken: cursorSyncToken,
      accentColor: themeManager.accentColor,
      showDivider: index < totalCount - 1,
      dividerIndent: rowDividerIndent,
      removeHelp: L10n.tr("Remove from Favourites"),
      onArtworkTap: {
        if isCurrentTrack {
          player.togglePlayPause()
        } else {
          player.playInNamedQueue(trackIDs, name: title, startAt: index)
        }
      },
      onArtistTap: {
        navigation.navigateToArtist(track.artist)
      },
      onAlbumTap: matchedAlbum.map { album in
        { navigation.navigateToAlbum(album) }
      },
      onToggleSelect: {
        toggleTrackSelection(track.id)
      },
      onMove: { from, to in
        library.moveFavourites(currentTrackIDs: trackIDs, from: IndexSet(integer: from), to: to)
      },
      onRemove: {
        removeFavouriteTrack(track.id)
      }
    )
    .listRowSeparator(.hidden)
    .listRowInsets(Self.fullBleedRowInsets)
    .listRowBackground(Color.clear)
    .contextMenu {
      if !isSelecting {
        TrackMenuItems(ids: [track.id], favouriteID: track.id)
      }
    }
  }

  private func toggleTrackSelection(_ trackID: String) {
    if selectedTrackIDs.contains(trackID) {
      selectedTrackIDs.remove(trackID)
    } else {
      selectedTrackIDs.insert(trackID)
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
  private func detailTrailingToolbarItems(tracks: [Track], trackIDs: [String]) -> some View {
    let selectableIDs = tracks.map(\.id)
    let allSelected =
      !selectableIDs.isEmpty && selectableIDs.allSatisfy { selectedTrackIDs.contains($0) }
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
        isSelecting = false
        selectedTrackIDs.removeAll()
      }
    } else {
      if !selectableIDs.isEmpty {
        toolbarButton(systemImage: "checkmark.circle", title: "Select") {
          selectedTrackIDs.removeAll()
          isSelecting = true
        }
      }
      if playlistID != nil {
        Button(L10n.tr("Add Songs"), systemImage: "plus") {
          showAddSongs = true
        }
        .help(L10n.tr("Add Songs"))
      }
      if !tracks.isEmpty {
        PlaylistSortMenu(currentOrder: currentSortOrder, descending: $sortDescending) { order in
          switch ref {
          case .favourites:
            library.sortFavourites(by: order, history: history)
          case .user(let id):
            library.sortPlaylist(id, by: order, history: history)
          }
        }
      }
      if playlistID != nil || !trackIDs.isEmpty {
        Menu(L10n.tr("More"), systemImage: "ellipsis.circle") {
          detailMoreMenu(trackIDs: trackIDs)
        }
      }
    }
  }

  private func removeFavouriteTrack(_ trackID: String) {
    guard library.isFavourite(trackID) else { return }
    library.toggleFavourite(trackID)
    toastManager.show(
      L10n.tr("Removed from favourites"),
      systemImage: "heart.slash",
      undoTitle: L10n.tr("Undo")
    ) {
      if !library.isFavourite(trackID) {
        library.toggleFavourite(trackID)
      }
    }
  }

  private func removePlaylistOffsets(_ offsets: IndexSet, playlistID: UUID) {
    let previousTrackIDs = library.playlists.first { $0.id == playlistID }?.trackIDs ?? []
    library.removeFromPlaylist(playlistID, at: offsets)
    toastManager.show(
      L10n.tr("Removed from playlist"),
      systemImage: "minus.circle",
      undoTitle: L10n.tr("Undo")
    ) {
      library.restorePlaylistTracks(playlistID, trackIDs: previousTrackIDs)
    }
  }

  @ViewBuilder
  private func heroHeader(tracks: [Track], trackIDs: [String], totalDuration: TimeInterval)
    -> some View
  {
    Group {
      if usesWideHero {
        HStack(alignment: .center, spacing: 22) {
          PlaylistArtworkView(
            tracks: tracks, isFavourites: isFavourites, size: 172, cornerRadius: 8)

          VStack(alignment: .leading, spacing: 10) {
            Text(title)
              .font(.title.bold())
              .lineLimit(2)

            Text(formatPlaylistSummary(count: tracks.count, duration: totalDuration))
              .font(.subheadline)
              .foregroundStyle(.secondary)

            ViewThatFits(in: .horizontal) {
              HStack(spacing: 12) {
                heroPlayButton(trackIDs: trackIDs, title: title)
                heroShuffleButton(trackIDs: trackIDs, title: title)
              }
              VStack(alignment: .leading, spacing: 10) {
                heroPlayButton(trackIDs: trackIDs, title: title)
                heroShuffleButton(trackIDs: trackIDs, title: title)
              }
            }
            .padding(.top, 2)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      } else {
        VStack(spacing: 12) {
          PlaylistArtworkView(
            tracks: tracks, isFavourites: isFavourites, size: 180, cornerRadius: 8)
          Text(title)
            .font(.title2.weight(.bold))
            .multilineTextAlignment(.center)
          Text(formatPlaylistSummary(count: tracks.count, duration: totalDuration))
            .font(.subheadline)
            .foregroundStyle(.secondary)
          ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
              heroPlayButton(trackIDs: trackIDs, title: title)
              heroShuffleButton(trackIDs: trackIDs, title: title)
            }
            VStack(spacing: 10) {
              heroPlayButton(trackIDs: trackIDs, title: title)
              heroShuffleButton(trackIDs: trackIDs, title: title)
            }
          }
        }
        .frame(maxWidth: .infinity)
      }
    }
    .padding(16)
    .padding(.vertical, 4)
  }

  private func heroPlayButton(trackIDs: [String], title: String) -> some View {
    let isPlayingThisPlaylist = PlaylistQueuePlaybackHelper.isPlayingQueue(
      player: player,
      ids: trackIDs,
      queueName: title
    )
    return Button {
      PlaylistQueuePlaybackHelper.togglePlayPauseOrStart(
        player: player,
        ids: trackIDs,
        queueName: title
      )
    } label: {
      DetailHeroButtonLabel(
        title: L10n.tr(isPlayingThisPlaylist ? "Pause" : "Play"),
        systemImage: isPlayingThisPlaylist ? "pause.fill" : "play.fill"
      )
    }
    .buttonStyle(
      EnlargedCapsuleButtonStyle(
        isProminent: true,
        accentColor: themeManager.accentColor,
        prominentForeground: themeManager.prominentAccentForegroundColor
      )
    )
    .disabled(trackIDs.isEmpty)
  }

  private func heroShuffleButton(trackIDs: [String], title: String) -> some View {
    Button {
      let start = Int.random(in: 0..<max(trackIDs.count, 1))
      player.playInNamedQueue(trackIDs, name: title, startAt: start, shuffle: true)
    } label: {
      DetailHeroButtonLabel(title: L10n.tr("Shuffle"), systemImage: "shuffle")
    }
    .buttonStyle(EnlargedCapsuleButtonStyle(isProminent: false))
    .disabled(trackIDs.isEmpty)
  }

  private var emptyStateView: some View {
    let descriptionText =
      isFavourites
      ? L10n.tr("Right-click any song to add it to your favourites.")
      : L10n.tr(
        "Add songs below, or right-click any song, album, or folder to add it to this playlist.")
    return VStack(spacing: 12) {
      ContentUnavailableView(
        L10n.tr("Nothing Here Yet"),
        systemImage: isFavourites ? "heart" : "music.note.list",
        description: Text(descriptionText)
      )
      if playlistID != nil {
        Button {
          showAddSongs = true
        } label: {
          Label(L10n.tr("Add Songs…"), systemImage: "plus")
        }
        .buttonStyle(.borderedProminent)
      }
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 12)
  }

  @ViewBuilder
  private func detailMoreMenu(trackIDs: [String]) -> some View {
    if !trackIDs.isEmpty {
      Button(L10n.tr("Edit All Songs' Tags…"), systemImage: "tag") {
        batchEditTarget = BatchEditTarget(trackIDs: trackIDs)
      }
      Divider()
      TrackMenuItems(ids: trackIDs)
    }
    if playlistID != nil {
      if !trackIDs.isEmpty {
        Divider()
      }
      Button(L10n.tr("Rename Playlist…"), systemImage: "pencil") {
        showRenameSheet = true
      }
      Button(L10n.tr("Delete Playlist"), systemImage: "trash", role: .destructive) {
        confirmDelete = true
      }
    }
  }
}

struct AddSongsToPlaylistSheet: View {
  private static let rowInsets = EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16)
  private static let fullBleedRowInsets = EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0)

  let playlistID: UUID
  private let explicitLibrary: LibraryStore?
  @Environment(LibraryStore.self) private var envLibrary: LibraryStore?
  @Environment(\.themeManager) private var themeManager
  @Environment(\.dismiss) private var dismiss

  @State private var query = ""
  @State private var selectedIDs: Set<String> = []

  init(playlistID: UUID, library: LibraryStore? = nil) {
    self.playlistID = playlistID
    self.explicitLibrary = library
  }

  private var resolvedLibrary: LibraryStore? {
    explicitLibrary ?? envLibrary
  }

  private var existingTrackIDs: Set<String> {
    guard let library = resolvedLibrary,
      let playlist = library.playlists.first(where: { $0.id == playlistID })
    else {
      return []
    }
    return Set(playlist.trackIDs)
  }

  private var filteredTracks: [Track] {
    let all = resolvedLibrary?.tracks ?? []
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return all }
    return all.filter {
      $0.title.localizedStandardContains(trimmed)
        || $0.artist.localizedStandardContains(trimmed)
        || $0.album.localizedStandardContains(trimmed)
    }
  }

  var body: some View {
    let tracks = filteredTracks
    let existing = existingTrackIDs
    NavigationStack {
      Group {
        if let library = resolvedLibrary {
          if library.tracks.isEmpty {
            ContentUnavailableView(
              L10n.tr("No Songs Yet"),
              systemImage: "music.note",
              description: Text(L10n.tr("Add a folder in the Folders tab to build your library."))
            )
          } else if tracks.isEmpty {
            ContentUnavailableView(
              L10n.tr("No matching songs"),
              systemImage: "magnifyingglass"
            )
          } else {
            List {
              ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                let isSelected = selectedIDs.contains(track.id)
                let alreadyInPlaylist = existing.contains(track.id)
                Button {
                  if isSelected {
                    selectedIDs.remove(track.id)
                  } else {
                    selectedIDs.insert(track.id)
                  }
                } label: {
                  HStack(spacing: 12) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                      .font(.title3)
                      .foregroundStyle(isSelected ? themeManager.accentColor : Color.secondary)

                    ArtworkView(artworkKey: track.artworkKey, size: 40)

                    VStack(alignment: .leading, spacing: 2) {
                      Text(track.title)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                      Text(
                        "\(L10n.displayArtist(track.artist)) — \(L10n.displayAlbum(track.album))"
                      )
                      .font(.footnote)
                      .foregroundStyle(.secondary)
                      .lineLimit(1)
                    }

                    Spacer(minLength: 8)

                    if alreadyInPlaylist {
                      Text(L10n.tr("Added"))
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                        .layoutPriority(1)
                    }

                    Text(formatTime(track.duration))
                      .font(.caption.monospacedDigit())
                      .foregroundStyle(.secondary)
                      .lineLimit(1)
                      .fixedSize(horizontal: true, vertical: false)
                      .layoutPriority(1)
                  }
                  .padding(Self.rowInsets)
                  .frame(maxWidth: .infinity, alignment: .leading)
                  .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .overlay(alignment: .bottom) {
                  if index < tracks.count - 1 {
                    AppDivider(preset: .row(leadingIndent: 100))
                      .allowsHitTesting(false)
                  }
                }
                .listRowSeparator(.hidden)
                .listRowInsets(Self.fullBleedRowInsets)
              }
            }
            .listStyle(.plain)
            .hiddenScrollBackgroundIfThemed(themeManager)
          }
        } else {
          ProgressView()
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background { ThemeBackdropView() }
      .navigationTitle(L10n.tr("Add Songs"))
      .modifier(PlaylistInlineNavTitleModifier())
      .searchable(text: $query, prompt: L10n.tr("Search songs to add"))
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(L10n.tr("Cancel"), role: .cancel) { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button(L10n.addSongsCount(selectedIDs.count)) {
            if let library = resolvedLibrary {
              let ordered = library.tracks.map(\.id).filter { selectedIDs.contains($0) }
              if !ordered.isEmpty {
                library.add(ordered, toPlaylist: playlistID)
              }
            }
            dismiss()
          }
          .fontWeight(.semibold)
          .disabled(selectedIDs.isEmpty)
        }
      }
    }
    .frame(minWidth: 480, idealWidth: 540, minHeight: 380, idealHeight: 460)
  }
}

private struct PlaylistBottomFadeMask: View {
  var height: CGFloat = 96

  @Environment(\.colorScheme) private var colorScheme

  private var bottomFadeColor: Color {
    colorScheme == .dark
      ? Color(nsColor: .windowBackgroundColor)
      : Color(nsColor: .windowBackgroundColor)
  }

  var body: some View {
    LinearGradient(
      stops: [
        .init(color: .clear, location: 0.0),
        .init(color: bottomFadeColor.opacity(0.45), location: 0.55),
        .init(color: bottomFadeColor.opacity(0.88), location: 1.0),
      ],
      startPoint: .top,
      endPoint: .bottom
    )
    .frame(height: height)
    .frame(maxWidth: .infinity, alignment: .bottom)
    .ignoresSafeArea(.all, edges: .bottom)
  }
}

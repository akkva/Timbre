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

struct DetailViewActivePreferenceKey: PreferenceKey {
  static let defaultValue: Bool = false
  static func reduce(value: inout Bool, nextValue: () -> Bool) {
    value = value || nextValue()
  }
}

struct AlbumsInlineNavTitleModifier: ViewModifier {
  func body(content: Content) -> some View {
    content
  }
}

struct EnlargedCapsuleButtonStyle: ButtonStyle {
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
enum NamedQueuePlaybackHelper {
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

struct CompactPlayShuffleIconButtons: View {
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

struct UnifiedPlayShuffleCapsuleRow: View {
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
  @AppStorage("albumSort") private var sort: AlbumSort = .title
  @AppStorage("albumSortDirection") private var sortDirection: AlbumSortDirection = .ascending

  var body: some View {
    AlbumCollectionContainer(
      navTitle: "Albums",
      emptyTitle: "No Albums Yet",
      emptySystemImage: "square.stack",
      emptyDescription: "Albums appear once your library has songs.",
      sourceAlbums: library.albums,
      isTopLevelActive: { nav in
        nav.sidebarSelection == .albums
          || (nav.selectedTab == .library && nav.librarySection == .albums)
      },
      sort: $sort,
      sortDirection: $sortDirection
    ) {
      EmptyView()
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

struct AlbumHoverLinkButton: View {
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

struct AlbumCardTrackingCursorRectView: NSViewRepresentable {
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

final class AlbumCardCursorTrackingNSView: NSView {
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

enum DetailHeaderCollapse {
  static func progress(scrollOffset: CGFloat, start: CGFloat = 60, end: CGFloat = 190) -> CGFloat {
    guard scrollOffset.isFinite, scrollOffset > start else { return 0 }
    return min(1, (scrollOffset - start) / max(1, end - start))
  }
}

struct StickyDetailHeader<Accessory: View>: View {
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
          let isCurrentTrack = player.currentTrack?.id == track.id
          let isPlayingCurrentTrack = isCurrentTrack && player.isPlaying
          AlbumNarrowTrackRowView(
            trackNumber: track.trackNumber ?? (index + 1),
            track: track,
            rowInsets: Self.rowInsets,
            isSelected: selectedTrackIDs.contains(track.id),
            isSelecting: isSelecting,
            isFavourite: library.isFavourite(track.id),
            isAvailable: library.isAvailable(track),
            isCurrentTrack: isCurrentTrack,
            isPlayingCurrentTrack: isPlayingCurrentTrack,
            accentColor: themeManager.accentColor,
            showDivider: !isLastTrack,
            dividerIndent: trackDividerIndent,
            onToggleFavourite: {
              library.toggleFavourite(track.id)
            },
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
            selectedTrackIDs = allSelected ? [] : Set(selectableIDs)
          },
          onAddToFavourites: {
            guard !selectedOrderedIDs.isEmpty else { return }
            AlbumBatchActions.addToFavourites(selectedOrderedIDs, library: library)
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
    .toolbar {
      ToolbarItemGroup(placement: .automatic) {
        if !selectableIDs.isEmpty {
          if isSelecting {
            AlbumToolbarIconButton(
              systemImage: allSelected ? "checklist.checked" : "checklist",
              title: allSelected ? "Deselect All" : "Select All"
            ) {
              selectedTrackIDs = allSelected ? [] : Set(selectableIDs)
            }
            AlbumToolbarIconButton(systemImage: "xmark.circle", title: "Done") {
              exitSelectionMode()
            }
          } else {
            AlbumToolbarIconButton(systemImage: "checkmark.circle", title: "Select") {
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
  let isFavourite: Bool
  let isAvailable: Bool
  let isCurrentTrack: Bool
  let isPlayingCurrentTrack: Bool
  let accentColor: Color
  let showDivider: Bool
  let dividerIndent: CGFloat
  let onToggleFavourite: () -> Void
  let onSelect: () -> Void

  @State private var isHovered = false

  private var showsPlayingIndicator: Bool {
    isCurrentTrack || isPlayingCurrentTrack
  }

  private var showsHeartSlot: Bool {
    isFavourite || isHovered
  }

  private var showsDisplacedIndicator: Bool {
    showsPlayingIndicator && showsHeartSlot
  }

  var body: some View {
    HStack(spacing: 10) {
      if isSelecting {
        Button(action: onSelect) {
          HStack(spacing: 10) {
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
              .font(.body)
              .foregroundStyle(isSelected ? accentColor : Color.secondary)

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
          .frame(maxWidth: .infinity, alignment: .leading)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      } else {
        Button(action: onSelect) {
          HStack(spacing: 10) {
            Text("\(trackNumber)")
              .font(.subheadline.monospacedDigit())
              .foregroundStyle(.secondary)
              .frame(width: 24, alignment: .trailing)

            TrackRow(
              track: track,
              isAvailable: isAvailable,
              showsArtwork: false,
              showsSubtitle: false,
              trailingAccessory: AnyView(trailingHeartAndIndicatorSlot),
              showsBuiltInPlayingIndicator: false
            )
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isAvailable)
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
      withAnimation(.easeOut(duration: 0.16)) {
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

  private var trailingHeartAndIndicatorSlot: some View {
    HStack(spacing: 4) {
      playingIndicatorView
        .frame(width: 24, height: 24)
        .opacity(showsDisplacedIndicator ? 1 : 0)
        .offset(x: showsDisplacedIndicator ? 0 : 28)
        .accessibilityHidden(!showsDisplacedIndicator)

      ZStack {
        playingIndicatorView
          .opacity((showsPlayingIndicator && !showsHeartSlot) ? 1 : 0)
          .accessibilityHidden(!(showsPlayingIndicator && !showsHeartSlot))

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
    Image(systemName: isPlayingCurrentTrack ? "waveform" : "pause.fill")
      .font(.system(size: 11, weight: .semibold))
      .foregroundStyle(accentColor)
      .symbolEffect(.variableColor.iterative, isActive: isPlayingCurrentTrack)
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

struct BottomFadeMask: View {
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

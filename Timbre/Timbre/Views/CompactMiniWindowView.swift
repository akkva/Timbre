import AppKit
import SwiftUI

struct CompactMiniWindowView: View {
  @Environment(PlayerController.self) private var player
  @Environment(LibraryStore.self) private var library
  @Environment(QueueStore.self) private var queues
  @Environment(PlayHistoryStore.self) private var history
  @Environment(NewPlaylistPrompt.self) private var newPlaylist: NewPlaylistPrompt?
  @Environment(SongInfoPrompt.self) private var songInfo: SongInfoPrompt?
  @Environment(DeleteItemPrompt.self) private var deletePrompt: DeleteItemPrompt?
  @Environment(\.lyricsStore) private var lyricsStore
  @Environment(\.themeManager) private var themeManager
  @Environment(\.languageManager) private var languageManager
  @Environment(\.toastManager) private var toastManager
  @Environment(\.openWindow) private var openWindow
  @Environment(\.dismiss) private var dismiss
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var colorScheme

  @State private var isWindowHovered = false
  @State private var isCloseHovered = false
  @State private var isArtworkHovered = false
  @State private var isTrackHovered = false
  @State private var isArtworkExpanded = false
  @State private var isArtworkResizing = false
  @State private var artworkExpandTask: Task<Void, Never>? = nil
  @State private var artworkSwitchDirection: MiniTrackSwitchDirection = .forward
  @State private var artworkDragOffset: CGFloat = 0
  @State private var lastObservedTrackID: String? = nil
  @State private var lastObservedQueueIndex: Int? = nil
  @State private var isVolumePopoverExpanded = false
  @State private var volumeDismissTask: Task<Void, Never>? = nil
  @State private var expandedPanel: SidePanel? = nil
  @State private var lastSidePanel: SidePanel = .queue
  @State private var didLongPressClosePanel = false
  @State private var isPanelMenuHovered = false
  @State private var fallbackNewPlaylist = NewPlaylistPrompt()
  @State private var fallbackSongInfo = SongInfoPrompt()

  @State private var frozenProgressFraction: Double? = nil
  @State private var frozenCurrentTime: Double? = nil
  @State private var frozenDuration: Double? = nil
  @State private var isScrubbing = false
  @State private var scrubbingFraction: Double = 0
  @State private var unfreezeTask: Task<Void, Never>? = nil

  @State private var drawerHeight: CGFloat = 0
  @State private var windowHeight: CGFloat? = nil
  @State private var isUserResizingWindow = false
  @State private var isPanelResizing = false
  @State private var anchorTopY: CGFloat? = nil
  @State private var windowAnchorController = MiniPlayerAnchorController()

  private static let defaultWidth: CGFloat = 310
  private static let minResizableWidth: CGFloat = 290
  private static let maxResizableWidth: CGFloat = 620
  private static let collapsedHeight: CGFloat = 160
  private static let expandedArtworkHeight: CGFloat = 468
  private static let expandedHeight: CGFloat = 536
  private static let minExpandedHeight: CGFloat = 320
  private static let maxExpandedHeight: CGFloat = 860
  private static let drawerOpenSpring = Animation.spring(
    response: 0.38,
    dampingFraction: 0.90,
    blendDuration: 0.12
  )
  private static let drawerCloseSpring = Animation.spring(
    response: 0.30,
    dampingFraction: 0.94,
    blendDuration: 0.08
  )

  private var hasExpandedArtworkPanel: Bool {
    isArtworkExpanded && expandedPanel != nil
  }

  private var hasDrawerPanel: Bool {
    !isArtworkExpanded && (expandedPanel != nil || isDrawerVisible)
  }

  private var hasExpandedBackdrop: Bool {
    hasExpandedArtworkPanel || hasDrawerPanel
  }

  private var backdropIntensity: Double {
    if hasExpandedArtworkPanel {
      return 1.0
    }
    if !isArtworkExpanded && isDrawerVisible {
      return 0.92 * Double(drawerFraction)
    }
    return 0.0
  }

  private var drawerExpandedHeight: CGFloat {
    Self.expandedHeight - Self.collapsedHeight
  }

  private var effectiveDrawerHeight: CGFloat {
    if isArtworkExpanded {
      return 0
    }
    if isPanelResizing {
      return max(drawerHeight, 0)
    }
    guard expandedPanel != nil else { return 0 }
    let targetWindowHeight = windowHeight ?? Self.expandedHeight
    let clampedWindowHeight = min(
      max(targetWindowHeight, Self.minExpandedHeight),
      Self.maxExpandedHeight
    )
    return max(clampedWindowHeight - Self.collapsedHeight, 0)
  }

  private var drawerFraction: CGFloat {
    min(max(effectiveDrawerHeight / max(drawerExpandedHeight, 1), 0), 1)
  }

  private var isDrawerVisible: Bool {
    !isArtworkExpanded
      && (expandedPanel != nil || effectiveDrawerHeight > 0.5 || drawerHeight > 0.5)
  }

  private var baseHeaderHeight: CGFloat {
    isArtworkExpanded ? Self.expandedArtworkHeight : Self.collapsedHeight
  }

  private var currentHeight: CGFloat {
    baseHeaderHeight + effectiveDrawerHeight
  }

  private var clampedDuration: Double {
    if let frozenDuration { return frozenDuration }
    return max(player.duration, 0)
  }

  private var clampedCurrentTime: Double {
    if let frozenCurrentTime { return frozenCurrentTime }
    let dur = max(player.duration, 0)
    return min(max(player.currentTime, 0), dur > 0 ? dur : max(player.currentTime, 0))
  }

  private var progressFraction: Double {
    if let frozenProgressFraction { return frozenProgressFraction }
    let total = max(max(player.duration, 0), 0.01)
    let cur = min(max(player.currentTime, 0), total)
    return min(max(cur / total, 0), 1)
  }

  private var artworkSwitchTransition: AnyTransition {
    guard !reduceMotion else { return .opacity }
    switch artworkSwitchDirection {
    case .forward:
      return .asymmetric(
        insertion: .scale(scale: 1.04)
          .combined(with: .offset(x: -20))
          .combined(with: .opacity),
        removal: .scale(scale: 0.92)
          .combined(with: .offset(x: 16))
          .combined(with: .opacity)
      )
    case .backward:
      return .asymmetric(
        insertion: .scale(scale: 1.04)
          .combined(with: .offset(x: 20))
          .combined(with: .opacity),
        removal: .scale(scale: 0.92)
          .combined(with: .offset(x: -16))
          .combined(with: .opacity)
      )
    }
  }

  private var expandedMetadataTransition: AnyTransition {
    guard !reduceMotion else { return .opacity }
    let sign: CGFloat = artworkSwitchDirection == .forward ? -1 : 1
    return .asymmetric(
      insertion: .opacity
        .combined(with: .offset(x: sign * 8))
        .combined(with: .scale(scale: 0.985, anchor: .leading)),
      removal: .opacity
        .combined(with: .offset(x: -sign * 8))
        .combined(with: .scale(scale: 0.985, anchor: .leading))
    )
  }

  private func bottomFadeMask(height: CGFloat) -> some View {
    let fadeHeight = max(min(28, height * 0.25), 0)
    return VStack(spacing: 0) {
      Color.black
      LinearGradient(
        colors: [.black, .clear],
        startPoint: .top,
        endPoint: .bottom
      )
      .frame(height: fadeHeight)
    }
  }

  private func subtitleParts(for track: Track?) -> (artist: String, album: String?) {
    guard let track else {
      return (L10n.tr("Pick a song from your library"), nil)
    }
    let artist = L10n.displayArtist(track.artist)
    let mirror = Mirror(reflecting: track)
    let album =
      mirror.children.first(where: { $0.label == "album" || $0.label == "albumTitle" })?
      .value as? String
    let trimmedAlbum = album?.trimmingCharacters(in: .whitespacesAndNewlines)
    return (artist, (trimmedAlbum?.isEmpty == false) ? trimmedAlbum : nil)
  }

  private func subtitleText(for track: Track?) -> String {
    let parts = subtitleParts(for: track)
    if let album = parts.album {
      return "\(parts.artist) — \(album)"
    }
    return parts.artist
  }

  @ViewBuilder
  private func favouriteButton(for track: Track, isFavourite: Bool) -> some View {
    Button {
      library.toggleFavourite(track.id)
    } label: {
      Image(systemName: isFavourite ? "heart.fill" : "heart")
        .font(.system(size: 9, weight: .semibold))
        .foregroundStyle(isFavourite ? Color.primary : .secondary.opacity(0.75))
        .frame(width: 16, height: 16)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .help(isFavourite ? L10n.tr("Remove from Favourites") : L10n.tr("Add to Favourites"))
    .accessibilityLabel(
      isFavourite ? L10n.tr("Remove from Favourites") : L10n.tr("Add to Favourites"))
  }

  private func formatTime(_ seconds: Double) -> String {
    guard seconds.isFinite && seconds > 0 else { return "0:00" }
    let totalSeconds = Int(seconds.rounded(.down))
    let hours = totalSeconds / 3600
    let minutes = (totalSeconds % 3600) / 60
    let secs = totalSeconds % 60
    if hours > 0 {
      return String(format: "%d:%02d:%02d", hours, minutes, secs)
    }
    return String(format: "%d:%02d", minutes, secs)
  }

  private func captureFreezeSnapshot() {
    let total = max(player.duration, 0)
    let cur = min(max(player.currentTime, 0), total > 0 ? total : max(player.currentTime, 0))
    frozenDuration = total
    frozenCurrentTime = cur
    frozenProgressFraction = min(max(cur / max(total, 0.01), 0), 1)
  }

  private func clearFreezeSnapshot() {
    frozenProgressFraction = nil
    frozenCurrentTime = nil
    frozenDuration = nil
  }

  private func toggleArtworkExpanded() {
    guard player.currentTrack != nil else { return }
    captureFreezeSnapshot()

    let currentTopY =
      windowAnchorController.currentWindowTopY()
      ?? NSApp.keyWindow?.frame.maxY
      ?? NSApp.mainWindow?.frame.maxY
    if anchorTopY == nil {
      anchorTopY = currentTopY
    }
    windowAnchorController.beginTransition(lockedTopY: anchorTopY)

    artworkExpandTask?.cancel()
    isArtworkResizing = true
    isArtworkHovered = false
    artworkDragOffset = 0

    let nextExpanded = !isArtworkExpanded
    let targetWindowHeight = nextExpanded ? Self.expandedArtworkHeight : Self.collapsedHeight
    if reduceMotion {
      isArtworkExpanded = nextExpanded
      expandedPanel = nil
      didLongPressClosePanel = false
      drawerHeight = 0
      windowHeight = nil
      windowAnchorController.animateWindowHeight(
        to: targetWindowHeight,
        minWidth: Self.minResizableWidth,
        maxWidth: Self.maxResizableWidth,
        duration: 0
      )
      isArtworkResizing = false
      anchorTopY = nil
      windowAnchorController.endTransition()
      clearFreezeSnapshot()
    } else {
      windowAnchorController.animateWindowHeight(
        to: targetWindowHeight,
        minWidth: Self.minResizableWidth,
        maxWidth: Self.maxResizableWidth,
        duration: 0.34
      )
      withAnimation(Self.drawerOpenSpring) {
        isArtworkExpanded = nextExpanded
        expandedPanel = nil
        didLongPressClosePanel = false
        drawerHeight = 0
        windowHeight = nil
      }
      artworkExpandTask = Task { @MainActor in
        try? await Task.sleep(for: .milliseconds(380))
        guard !Task.isCancelled else { return }
        isArtworkResizing = false
        anchorTopY = nil
        windowAnchorController.endTransition()
        clearFreezeSnapshot()
      }
    }
  }

  private func togglePanel(_ target: SidePanel) {
    captureFreezeSnapshot()

    let currentPanel = expandedPanel
    let isClosing = (currentPanel == target)
    let nextPanel: SidePanel? = isClosing ? nil : target

    if let nextPanel {
      lastSidePanel = nextPanel
    }

    unfreezeTask?.cancel()

    if isArtworkExpanded {
      if reduceMotion {
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) {
          expandedPanel = nextPanel
        }
        clearFreezeSnapshot()
      } else {
        withAnimation(Self.drawerOpenSpring) {
          expandedPanel = nextPanel
        }
        unfreezeTask = Task { @MainActor in
          try? await Task.sleep(for: .milliseconds(420))
          guard !Task.isCancelled else { return }
          clearFreezeSnapshot()
        }
      }
      return
    }

    let currentTopY =
      windowAnchorController.currentWindowTopY()
      ?? NSApp.keyWindow?.frame.maxY
      ?? NSApp.mainWindow?.frame.maxY
    if anchorTopY == nil {
      anchorTopY = currentTopY
    }
    windowAnchorController.beginTransition(lockedTopY: anchorTopY)

    if isClosing {
      isPanelResizing = true
      let currentDrawer = effectiveDrawerHeight
      drawerHeight = currentDrawer
      if reduceMotion {
        drawerHeight = 0
        windowHeight = nil
        expandedPanel = nil
        isPanelResizing = false
        anchorTopY = nil
        windowAnchorController.animateWindowHeight(
          to: Self.collapsedHeight,
          minWidth: Self.minResizableWidth,
          maxWidth: Self.maxResizableWidth,
          duration: 0
        )
        anchorTopY = nil
        windowAnchorController.endTransition()
        clearFreezeSnapshot()
      } else {
        windowAnchorController.animateWindowHeight(
          to: Self.collapsedHeight,
          minWidth: Self.minResizableWidth,
          maxWidth: Self.maxResizableWidth,
          duration: 0.24
        )
        withAnimation(Self.drawerCloseSpring) {
          drawerHeight = 0
        }
        unfreezeTask = Task { @MainActor in
          try? await Task.sleep(for: .milliseconds(280))
          guard !Task.isCancelled else { return }
          var instant = Transaction()
          instant.disablesAnimations = true
          withTransaction(instant) {
            expandedPanel = nil
            windowHeight = nil
            isPanelResizing = false
            anchorTopY = nil
            clearFreezeSnapshot()
          }
          windowAnchorController.endTransition()
        }
      }
      return
    }

    if currentPanel == nil {
      isPanelResizing = true
      let targetOpenHeight = windowHeight ?? Self.expandedHeight
      var instant = Transaction()
      instant.disablesAnimations = true
      withTransaction(instant) {
        expandedPanel = nextPanel
        drawerHeight = 0
        windowHeight = targetOpenHeight
      }

      if reduceMotion {
        drawerHeight = max(targetOpenHeight - Self.collapsedHeight, 0)
        windowAnchorController.animateWindowHeight(
          to: targetOpenHeight,
          minWidth: Self.minResizableWidth,
          maxWidth: Self.maxResizableWidth,
          duration: 0
        )
        isPanelResizing = false
        anchorTopY = nil
        windowAnchorController.endTransition()
        clearFreezeSnapshot()
      } else {
        windowAnchorController.animateWindowHeight(
          to: targetOpenHeight,
          minWidth: Self.minResizableWidth,
          maxWidth: Self.maxResizableWidth,
          duration: 0.30
        )
        withAnimation(Self.drawerOpenSpring) {
          drawerHeight = max(targetOpenHeight - Self.collapsedHeight, 0)
        }
        unfreezeTask = Task { @MainActor in
          try? await Task.sleep(for: .milliseconds(340))
          guard !Task.isCancelled else { return }
          isPanelResizing = false
          anchorTopY = nil
          windowAnchorController.endTransition()
          clearFreezeSnapshot()
        }
      }
    } else {
      if reduceMotion {
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) {
          expandedPanel = nextPanel
        }
        windowAnchorController.endTransition()
        clearFreezeSnapshot()
      } else {
        withAnimation(TimbreMotion.viewSwitch(reduceMotion: reduceMotion)) {
          expandedPanel = nextPanel
        }
        unfreezeTask = Task { @MainActor in
          try? await Task.sleep(for: .milliseconds(240))
          guard !Task.isCancelled else { return }
          windowAnchorController.endTransition()
          clearFreezeSnapshot()
        }
      }
    }
  }

  var body: some View {
    let track = player.currentTrack

    VStack(spacing: 0) {
      headerSection(track: track)
        .frame(height: baseHeaderHeight, alignment: .top)
        .frame(maxWidth: .infinity)
        .compositingGroup()
        .zIndex(30)

      if isDrawerVisible {
        VStack(spacing: 0) {
          if expandedPanel != nil {
            drawerSwitcher
              .padding(.bottom, 2)
              .frame(maxWidth: .infinity, maxHeight: .infinity)
              .opacity(Double(drawerFraction))
              .offset(y: (1 - drawerFraction) * -10)
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .frame(height: max(effectiveDrawerHeight, 0), alignment: .top)
        .mask {
          GeometryReader { proxy in
            bottomFadeMask(height: proxy.size.height)
          }
        }
        .clipped()
        .zIndex(20)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    .frame(
      minWidth: Self.minResizableWidth,
      idealWidth: Self.defaultWidth,
      maxWidth: Self.maxResizableWidth,
      minHeight: (isPanelResizing || isArtworkResizing)
        ? Self.collapsedHeight
        : ((!isArtworkExpanded && expandedPanel != nil)
          ? Self.minExpandedHeight : baseHeaderHeight),
      idealHeight: currentHeight,
      maxHeight: (isPanelResizing || isArtworkResizing)
        ? Self.maxExpandedHeight
        : ((!isArtworkExpanded && expandedPanel != nil)
          ? Self.maxExpandedHeight : baseHeaderHeight),
      alignment: .top
    )
    .background {
      MiniPlayerTopAnchorWindowSync(
        controller: windowAnchorController,
        isExpanded: !isArtworkExpanded && expandedPanel != nil,
        isTransitioning: isPanelResizing || isArtworkResizing,
        pinnedTopY: anchorTopY,
        minWidth: Self.minResizableWidth,
        maxWidth: Self.maxResizableWidth,
        collapsedHeight: baseHeaderHeight,
        minExpandedHeight: Self.minExpandedHeight,
        maxExpandedHeight: Self.maxExpandedHeight,
        onWindowHeightChange: { height, isDragging in
          isUserResizingWindow = isDragging
          if !isArtworkExpanded && expandedPanel != nil && !isPanelResizing {
            windowHeight = height
          }
        }
      )
    }
    .overlay(alignment: .topTrailing) {
      Button {
        dismiss()
      } label: {
        Image(systemName: "xmark")
          .font(.system(size: 8, weight: .bold))
          .foregroundStyle(.primary.opacity(isCloseHovered ? 0.95 : 0.65))
          .frame(width: 16, height: 16)
          .scaleEffect(isCloseHovered ? 1.06 : 1.0)
          .contentShape(Circle())
      }
      .buttonStyle(
        CompactDockIconButtonStyle(
          isHovered: isCloseHovered,
          reduceMotion: reduceMotion
        )
      )
      .onHover { isCloseHovered = $0 }
      .padding(.top, 6)
      .padding(.trailing, 10)
      .opacity(isWindowHovered ? 1 : 0)
      .allowsHitTesting(isWindowHovered)
      .animation(reduceMotion ? nil : .easeInOut(duration: 0.14), value: isWindowHovered)
      .help(L10n.tr("Close"))
      .accessibilityLabel(L10n.tr("Close"))
      .zIndex(40)
    }
    .onHover { isWindowHovered = $0 }
    .onAppear {
      lastObservedTrackID = track?.id
      lastObservedQueueIndex = queues.active?.currentIndex
    }
    .onChange(of: track?.id) { oldID, newID in
      let currentIndex = queues.active?.currentIndex
      if oldID != nil, newID != nil, oldID != newID {
        if let prevIdx = lastObservedQueueIndex, let curIdx = currentIndex, prevIdx != curIdx {
          artworkSwitchDirection = curIdx < prevIdx ? .backward : .forward
        }
      }
      lastObservedTrackID = newID
      lastObservedQueueIndex = currentIndex
      if newID == nil {
        isArtworkHovered = false
        artworkDragOffset = 0
      }
    }
    .onDisappear {
      didLongPressClosePanel = false
      unfreezeTask?.cancel()
      artworkExpandTask?.cancel()
      volumeDismissTask?.cancel()
      windowAnchorController.endTransition()
    }
    .background {
      ZStack {
        playerBarLikeBackground
        ArtworkAmbientBackdrop(
          artworkKey: track?.artworkKey,
          isActive: hasExpandedBackdrop,
          intensity: backdropIntensity,
          colorScheme: colorScheme,
          reduceMotion: reduceMotion
        )
      }
    }
    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    .environment(\.locale, languageManager.effectiveLocale)
    .applyTheme(themeManager)
  }

  @ViewBuilder
  private func headerSection(track: Track?) -> some View {
    let queue = queues.active
    let isShuffleOn = queue?.shuffle ?? false
    let repeatMode = queue?.repeatMode ?? .off
    let isRepeatOn = repeatMode != .off
    let hasPanel = hasExpandedArtworkPanel
    let isExpandedArtworkOnly = isArtworkExpanded && !hasPanel
    let useExpandedSwitchTransitions = isExpandedArtworkOnly && !isArtworkResizing && !reduceMotion
    let artworkPauseScale: CGFloat =
      (isExpandedArtworkOnly && !reduceMotion)
      ? (player.isPlaying ? 1.0 : 0.88)
      : 1.0

    GeometryReader { geo in
      let collapsedArtworkSide: CGFloat = 52
      let miniArtworkSide: CGFloat = 42
      let horizontalPadding: CGFloat = 16
      let controlsAreaHeight: CGFloat = 86
      let titleBlockHeight: CGFloat = isArtworkExpanded ? 56 : 50
      let collapsedHeaderShiftY: CGFloat = 6
      let topPadding: CGFloat =
        isArtworkExpanded
        ? min(26, max(18, geo.size.height * 0.045))
        : (12 + collapsedHeaderShiftY)

      let maxSideByHeight = max(
        geo.size.height - topPadding - titleBlockHeight - controlsAreaHeight - 28,
        120
      )
      let maxSideByWidth = max(geo.size.width - horizontalPadding * 2, 120)
      let expandedArtworkSide = min(maxSideByWidth, maxSideByHeight)

      let isCenteredArtwork = isExpandedArtworkOnly

      let targetArtworkSide: CGFloat = {
        if !isArtworkExpanded {
          return collapsedArtworkSide
        }
        return hasPanel ? miniArtworkSide : expandedArtworkSide
      }()

      let targetArtworkRadius: CGFloat = {
        if !isArtworkExpanded {
          return (isArtworkHovered && track != nil) ? 11 : 10
        }
        return hasPanel ? 8 : 16
      }()

      let artworkOffsetX: CGFloat = {
        if !isArtworkExpanded {
          return 14
        }
        if isCenteredArtwork {
          return max((geo.size.width - targetArtworkSide) / 2, horizontalPadding)
        }
        return horizontalPadding
      }()
      let artworkOffsetY: CGFloat = topPadding

      let titleOffsetX: CGFloat = {
        if !isArtworkExpanded {
          return 14 + collapsedArtworkSide + 12
        }
        if hasPanel {
          return horizontalPadding + miniArtworkSide + 10
        }
        return artworkOffsetX
      }()

      let titleOffsetY: CGFloat = {
        if !isArtworkExpanded {
          return topPadding + 5
        }
        if hasPanel {
          return max(topPadding - 3, 4)
        }
        let anchoredBottomY = geo.size.height - controlsAreaHeight - titleBlockHeight - 2
        let minBelowArtworkY = artworkOffsetY + targetArtworkSide + 8
        return max(minBelowArtworkY, anchoredBottomY)
      }()

      let titleBlockWidth: CGFloat = {
        if isCenteredArtwork {
          return max(targetArtworkSide, 40)
        }
        return max(geo.size.width - titleOffsetX - 16, 40)
      }()

      let artworkScale = targetArtworkSide / max(expandedArtworkSide, 1)
      let visualRadius = targetArtworkRadius / max(artworkScale, 0.01)

      ZStack(alignment: .topLeading) {
        if isArtworkExpanded {
          let drawerTopY: CGFloat = max(topPadding - 3, 4) + miniArtworkSide + 6
          let bottomControlsReserve: CGFloat = 84
          let drawerHeightInHeader = max(geo.size.height - drawerTopY - bottomControlsReserve, 0)

          drawerSwitcher
            .id("expandedPanelContainer")
            .frame(
              width: max(geo.size.width, 0),
              height: drawerHeightInHeader,
              alignment: .top
            )
            .mask {
              bottomFadeMask(height: drawerHeightInHeader)
            }
            .clipped()
            .scaleEffect(hasPanel ? 1.0 : 0.90, anchor: .topLeading)
            .opacity(hasPanel ? 1.0 : 0.0)
            .offset(x: 0, y: drawerTopY)
            .allowsHitTesting(hasPanel)
        }

        ZStack(alignment: .leading) {
          let parts = subtitleParts(for: track)
          VStack(alignment: .leading, spacing: 1.5) {
            HStack(spacing: 4) {
              Text(track?.title ?? L10n.tr("Not Playing"))
                .font(
                  isExpandedArtworkOnly
                    ? .headline.weight(.semibold) : .subheadline.weight(.semibold)
                )
                .lineLimit(1)

              if let track {
                let isFav = library.isFavourite(track.id)
                if isFav || isTrackHovered {
                  favouriteButton(for: track, isFavourite: isFav)
                }
              }
            }
            .frame(height: isExpandedArtworkOnly ? 20 : 18, alignment: .leading)

            Text(parts.artist)
              .font(.caption)
              .lineLimit(1)

            if let album = parts.album {
              Text(album)
                .font(.caption2)
                .foregroundStyle(
                  hasExpandedBackdrop
                    ? Color.primary.opacity(0.62)
                    : .secondary
                )
                .lineLimit(1)
            }
          }
          .id(track?.id ?? "none")
          .transition(useExpandedSwitchTransitions ? expandedMetadataTransition : .opacity)
        }
        .animation(
          useExpandedSwitchTransitions
            ? .spring(response: 0.34, dampingFraction: 0.88) : nil,
          value: track?.id
        )
        .frame(width: titleBlockWidth, alignment: .leading)
        .onHover { isTrackHovered = $0 }
        .offset(x: titleOffsetX, y: titleOffsetY)

        Button {
          if hasPanel {
            withAnimation(Self.drawerCloseSpring) {
              expandedPanel = nil
            }
          } else {
            toggleArtworkExpanded()
          }
        } label: {
          ZStack(alignment: .bottomTrailing) {
            ZStack {
              if let track {
                ArtworkView(
                  artworkKey: track.artworkKey,
                  size: expandedArtworkSide,
                  cornerRadius: visualRadius
                )
                .id(track.id)
                .transition(useExpandedSwitchTransitions ? artworkSwitchTransition : .opacity)
              } else {
                ArtworkView(
                  artworkKey: nil,
                  size: expandedArtworkSide,
                  cornerRadius: visualRadius
                )
              }
            }
            .frame(width: expandedArtworkSide, height: expandedArtworkSide)
            .clipShape(RoundedRectangle(cornerRadius: visualRadius, style: .continuous))
            .compositingGroup()
            .scaleEffect(artworkPauseScale)
            .animation(
              (isArtworkResizing || reduceMotion)
                ? nil : .spring(response: 0.42, dampingFraction: 0.78),
              value: player.isPlaying
            )
            .animation(
              useExpandedSwitchTransitions
                ? .spring(response: 0.38, dampingFraction: 0.86) : nil,
              value: track?.id
            )
            .shadow(
              color: .black.opacity(hasPanel ? 0.16 : 0.22),
              radius: hasPanel ? 4 : 10,
              y: hasPanel ? 2 : 5
            )

            if isExpandedArtworkOnly {
              let showCollapseIcon = isArtworkHovered
              Image(systemName: "arrow.down.right.and.arrow.up.left")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(Circle().fill(.black.opacity(0.45)))
                .padding(10)
                .opacity(showCollapseIcon ? 1 : 0)
                .allowsHitTesting(showCollapseIcon)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.14), value: showCollapseIcon)
            } else if !isArtworkExpanded && isArtworkHovered && track != nil {
              let inverseScale = 1 / max(artworkScale, 0.01)

              Color.black.opacity(0.34)
                .clipShape(RoundedRectangle(cornerRadius: visualRadius, style: .continuous))

              Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.25), radius: 1, x: 0, y: 1)
                .scaleEffect(inverseScale)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
          }
          .scaleEffect(artworkScale, anchor: .topLeading)
          .frame(width: targetArtworkSide, height: targetArtworkSide, alignment: .topLeading)
          .offset(x: isExpandedArtworkOnly && !reduceMotion ? artworkDragOffset : 0)
          .simultaneousGesture(
            DragGesture(minimumDistance: 24)
              .onChanged { value in
                guard isExpandedArtworkOnly, track != nil else { return }
                guard abs(value.translation.width) > abs(value.translation.height) * 1.15 else {
                  return
                }
                artworkDragOffset = reduceMotion ? 0 : value.translation.width * 0.35
              }
              .onEnded { value in
                guard isExpandedArtworkOnly, track != nil else {
                  artworkDragOffset = 0
                  return
                }
                if abs(value.translation.width) > abs(value.translation.height) {
                  if value.translation.width > 60 || value.predictedEndTranslation.width > 100 {
                    artworkSwitchDirection = .forward
                    player.next()
                  } else if value.translation.width < -60
                    || value.predictedEndTranslation.width < -100
                  {
                    artworkSwitchDirection = .backward
                    player.previous()
                  }
                }
                withAnimation(TimbreMotion.panelToggle(reduceMotion: reduceMotion)) {
                  artworkDragOffset = 0
                }
              }
          )
        }
        .buttonStyle(.plain)
        .disabled(track == nil)
        .offset(x: artworkOffsetX, y: artworkOffsetY)
        .onHover { hovering in
          guard track != nil else {
            isArtworkHovered = false
            return
          }
          withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.14)) {
            isArtworkHovered = hovering
          }
        }
        .help(
          hasPanel
            ? L10n.tr("Show Artwork")
            : (isArtworkExpanded ? L10n.tr("Collapse Artwork") : L10n.tr("Expand Artwork"))
        )
        .accessibilityLabel(
          hasPanel
            ? L10n.tr("Show Artwork")
            : (isArtworkExpanded ? L10n.tr("Collapse Artwork") : L10n.tr("Expand Artwork"))
        )
        .contextMenu {
          if let track {
            CompactArtworkContextMenuItems(track: track)
          }
        }

        VStack(spacing: 10) {
          progressRow(track: track)
          transportRow(
            track: track,
            hasQueue: queue != nil,
            isShuffleOn: isShuffleOn,
            repeatMode: repeatMode,
            isRepeatOn: isRepeatOn
          )
        }
        .padding(.horizontal, isArtworkExpanded ? 16 : 14)
        .padding(.bottom, isArtworkExpanded ? 14 : 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .animation(
        reduceMotion ? nil : Self.drawerOpenSpring,
        value: isArtworkExpanded
      )
      .animation(
        reduceMotion ? nil : Self.drawerOpenSpring,
        value: hasPanel
      )
      .background {
        MiniPlayerHeaderDragHandle()
      }
    }
  }

  @ViewBuilder
  private func progressRow(track: Track?) -> some View {
    HStack(spacing: 8) {
      Text(formatTime(clampedCurrentTime))
        .font(.caption2.monospacedDigit())
        .foregroundStyle(.secondary)
        .fixedSize()

      ProgressBarTrack(
        fraction: isScrubbing ? scrubbingFraction : progressFraction,
        isEnabled: track != nil,
        onScrubChanged: { fraction, isDragging in
          let dur = max(player.duration, 0)
          let clamped = min(max(fraction, 0), 1)
          isScrubbing = isDragging
          scrubbingFraction = clamped
          frozenProgressFraction = clamped
          frozenDuration = dur
          frozenCurrentTime = clamped * dur
        },
        onScrubEnded: { fraction in
          let dur = max(player.duration, 0)
          let clamped = min(max(fraction, 0), 1)
          let targetTime = clamped * dur
          scrubbingFraction = clamped
          frozenProgressFraction = clamped
          frozenDuration = dur
          frozenCurrentTime = targetTime
          if dur > 0 {
            player.seek(to: targetTime)
          }
          unfreezeTask?.cancel()
          unfreezeTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled else { return }
            isScrubbing = false
            if !isPanelResizing && !isArtworkResizing {
              clearFreezeSnapshot()
            }
          }
        }
      )
      .frame(maxWidth: .infinity, minHeight: 16, maxHeight: 16)
      .contentShape(Rectangle())
      .accessibilityLabel(L10n.tr("Seek"))

      Text(formatTime(clampedDuration))
        .font(.caption2.monospacedDigit())
        .foregroundStyle(.secondary)
        .fixedSize()
    }
    .frame(height: 16)
    .fixedSize(horizontal: false, vertical: true)
  }

  @ViewBuilder
  private func transportRow(
    track: Track?,
    hasQueue: Bool,
    isShuffleOn: Bool,
    repeatMode: RepeatMode,
    isRepeatOn: Bool
  ) -> some View {
    HStack(spacing: 4) {
      panelMenuButton

      Spacer(minLength: 2)

      HStack(spacing: 4) {
        DockIconButton(
          title: L10n.tr("Shuffle"),
          systemImage: "shuffle",
          font: .system(size: 12, weight: .medium),
          foreground: Color.primary.opacity(isShuffleOn ? 0.92 : 0.42),
          isSelected: isShuffleOn,
          width: 26,
          height: 26
        ) {
          player.toggleShuffle()
        }
        .disabled(!hasQueue)

        CompactTransportSkipButton(
          title: L10n.tr("Previous"),
          direction: .previous,
          font: .system(size: 14, weight: .semibold),
          foreground: Color.primary.opacity(0.82),
          width: 28,
          height: 28
        ) {
          artworkSwitchDirection = .backward
          player.previous()
        }
        .disabled(track == nil || !hasQueue)

        DockIconButton(
          title: L10n.tr("Play or Pause"),
          systemImage: player.isPlaying ? "pause.fill" : "play.fill",
          font: .system(size: 20, weight: .semibold),
          foreground: Color.primary.opacity(0.88),
          width: 34,
          height: 34
        ) {
          player.togglePlayPause()
        }
        .disabled(track == nil)
        .contentTransition(.symbolEffect(.replace))
        .animation(TimbreMotion.symbolToggle(reduceMotion: reduceMotion), value: player.isPlaying)

        CompactTransportSkipButton(
          title: L10n.tr("Next"),
          direction: .next,
          font: .system(size: 14, weight: .semibold),
          foreground: Color.primary.opacity(0.82),
          width: 28,
          height: 28
        ) {
          artworkSwitchDirection = .forward
          player.next()
        }
        .disabled(track == nil || !hasQueue)

        DockIconButton(
          title: L10n.tr("Repeat"),
          systemImage: repeatMode == .one ? "repeat.1" : "repeat",
          font: .system(size: 12, weight: .medium),
          foreground: Color.primary.opacity(isRepeatOn ? 0.92 : 0.42),
          isSelected: isRepeatOn,
          width: 26,
          height: 26
        ) {
          player.cycleRepeat()
        }
        .disabled(!hasQueue)
      }

      Spacer(minLength: 2)

      ZStack(alignment: .trailing) {
        DockIconButton(
          title: L10n.tr("Volume"),
          systemImage: volumeIconName,
          font: .system(size: 13, weight: .semibold),
          foreground: Color.primary.opacity(isVolumePopoverExpanded ? 0.96 : 0.72),
          isSelected: isVolumePopoverExpanded,
          width: 26,
          height: 26
        ) {
          withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.84)) {
            isVolumePopoverExpanded.toggle()
          }
        }
        .opacity(isVolumePopoverExpanded ? 0 : 1)
        .allowsHitTesting(!isVolumePopoverExpanded)

        if isVolumePopoverExpanded {
          MiniVolumePopoverPill(
            volume: player.volume,
            isMuted: player.isMuted,
            reduceMotion: reduceMotion,
            onToggleMute: {
              player.toggleMute()
            },
            onChangeVolume: { newVal in
              if player.isMuted && newVal > 0.001 {
                player.toggleMute()
              }
              player.volume = Float(newVal)
            },
            onDismiss: {
              withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.84)) {
                isVolumePopoverExpanded = false
              }
            }
          )
          .transition(.opacity)
          .zIndex(10)
        }
      }
      .frame(width: 26, height: 26, alignment: .trailing)
    }
    .animation(
      reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.84),
      value: isVolumePopoverExpanded)
  }

  private var drawerSwitcher: some View {
    let activePanel = expandedPanel ?? lastSidePanel
    let closePanel = {
      if let current = expandedPanel {
        togglePanel(current)
      }
    }

    return Group {
      switch activePanel {
      case .lyrics:
        drawerContent(for: .lyrics, onDone: closePanel)
          .padding(.horizontal, 8)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .transition(
            reduceMotion
              ? .opacity
              : .asymmetric(
                insertion: .opacity.combined(
                  with: .offset(x: -TimbreMotion.peerSlideOffset * 0.45)),
                removal: .opacity
              )
          )
      case .queue:
        drawerContent(for: .queue, onDone: closePanel)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .transition(
            reduceMotion
              ? .opacity
              : .asymmetric(
                insertion: .opacity.combined(with: .offset(x: TimbreMotion.peerSlideOffset * 0.45)),
                removal: .opacity
              )
          )
      }
    }
    .id(activePanel)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .clipped()
    .animation(TimbreMotion.viewSwitch(reduceMotion: reduceMotion), value: activePanel)
  }

  @ViewBuilder
  private var playerBarLikeBackground: some View {
    let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
    let normalizedBackdrop = min(max(backdropIntensity, 0), 1)
    if #available(macOS 26.0, *) {
      Color.clear
        .glassEffect(.regular.interactive(), in: shape)
        .opacity(1.0 - 0.35 * normalizedBackdrop)
    } else {
      Color.clear
        .background(.ultraThinMaterial, in: shape)
        .opacity(1.0 - 0.28 * normalizedBackdrop)
        .overlay {
          shape.strokeBorder(Color.primary.opacity(0.16), lineWidth: 0.8)
        }
    }
  }

  private func panelToggleButton(
    panel: SidePanel,
    systemImage: String,
    label: String
  ) -> some View {
    let isActive = expandedPanel == panel && (isArtworkExpanded || drawerFraction > 0.05)
    return DockIconButton(
      title: label,
      systemImage: systemImage,
      font: .system(size: 13, weight: .semibold),
      foreground: Color.primary.opacity(isActive ? 0.96 : 0.72),
      isSelected: isActive,
      width: 28,
      height: 26
    ) {
      togglePanel(panel)
    }
    .accessibilityAddTraits(isActive ? .isSelected : [])
  }

  private var panelMenuButton: some View {
    let activePanel = expandedPanel ?? lastSidePanel
    let isPanelOpen = expandedPanel != nil && (isArtworkExpanded || drawerFraction > 0.05)
    let activeIcon = activePanel == .lyrics ? "quote.bubble" : "list.bullet"
    let nextPanel: SidePanel = activePanel == .lyrics ? .queue : .lyrics
    let helpText: String = {
      if !isPanelOpen {
        return L10n.tr("Lyrics & Queue")
      }
      let nextTitle = activePanel == .lyrics ? L10n.tr("Queue") : L10n.tr("Lyrics")
      return "\(L10n.tr("Switch to %@", nextTitle)) · \(L10n.tr("Long press to close"))"
    }()

    return Button {
      if didLongPressClosePanel {
        didLongPressClosePanel = false
        return
      }
      if expandedPanel != nil {
        togglePanel(nextPanel)
      } else {
        togglePanel(lastSidePanel)
      }
    } label: {
      Image(systemName: activeIcon)
        .font(.system(size: 13, weight: .semibold))
        .symbolVariant(isPanelOpen ? .fill : .none)
        .foregroundStyle(Color.primary.opacity(isPanelOpen ? 0.96 : 0.72))
        .contentTransition(.symbolEffect(.replace))
        .frame(width: 28, height: 26)
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
    .buttonStyle(
      CompactDockIconButtonStyle(
        isHovered: isPanelMenuHovered,
        reduceMotion: reduceMotion
      )
    )
    .simultaneousGesture(
      LongPressGesture(minimumDuration: 0.45)
        .onEnded { _ in
          guard let current = expandedPanel else { return }
          didLongPressClosePanel = true
          togglePanel(current)
        }
    )
    .onChange(of: expandedPanel) { _, newValue in
      if newValue == nil {
        didLongPressClosePanel = false
      }
    }
    .onHover { isPanelMenuHovered = $0 }
    .help(helpText)
    .accessibilityLabel(L10n.tr("Lyrics & Queue"))
  }

  @ViewBuilder
  private func drawerContent(for panel: SidePanel, onDone: @escaping () -> Void) -> some View {
    let base = Group {
      switch panel {
      case .lyrics:
        LyricsView(showsOptionsMenu: false, onDone: onDone)
          .environment(\.miniPlayerLyricsHighlightColor, .primary)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      case .queue:
        QueuesView(
          embeddedInInspector: true,
          isMiniPlayerInspector: true,
          usesNeutralAccent: true,
          showsToolbarActions: false,
          allowsSubtitleNavigation: false,
          rowContextMenuOptions: .compactMiniPlayer,
          onDone: onDone
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.top, -2)
      }
    }
    .environment(library)
    .environment(player)
    .environment(queues)
    .environment(history)
    .environment(newPlaylist ?? fallbackNewPlaylist)
    .environment(songInfo ?? fallbackSongInfo)
    .environment(\.lyricsStore, lyricsStore)
    .environment(\.languageManager, languageManager)
    .environment(\.locale, languageManager.effectiveLocale)
    .applyTheme(themeManager)

    if let deletePrompt {
      base.environment(deletePrompt)
    } else {
      base
    }
  }

  private var volumeIconName: String {
    let effectiveVolume = Double(player.isMuted ? 0 : min(max(player.volume, 0), 1))
    if player.isMuted || effectiveVolume <= 0.001 { return "speaker.slash.fill" }
    if effectiveVolume < 0.34 { return "speaker.wave.1.fill" }
    if effectiveVolume < 0.67 { return "speaker.wave.2.fill" }
    return "speaker.wave.3.fill"
  }
}

private enum MiniTrackSwitchDirection {
  case forward
  case backward
}

private struct ArtworkAmbientBackdrop: View {
  let artworkKey: String?
  let isActive: Bool
  let intensity: Double
  let colorScheme: ColorScheme
  let reduceMotion: Bool

  @State private var baseKey: String?
  @State private var overlayKey: String?
  @State private var overlayOpacity: Double = 0
  @State private var transitionTask: Task<Void, Never>?

  private var fallbackBaseColor: Color {
    colorScheme == .dark
      ? Color(red: 0.11, green: 0.11, blue: 0.13)
      : Color(red: 0.78, green: 0.79, blue: 0.82)
  }

  var body: some View {
    ZStack {
      fallbackBaseColor

      if let baseKey {
        blurredLayer(key: baseKey)
      }

      if let overlayKey {
        blurredLayer(key: overlayKey)
          .opacity(overlayOpacity)
      }

      Rectangle()
        .fill(
          colorScheme == .dark
            ? Color.black.opacity(0.36)
            : Color(red: 0.86, green: 0.87, blue: 0.89).opacity(0.42)
        )

      LinearGradient(
        colors: colorScheme == .dark
          ? [Color.black.opacity(0.24), Color.clear, Color.black.opacity(0.44)]
          : [
            Color(red: 0.88, green: 0.89, blue: 0.91).opacity(0.32),
            Color.clear,
            Color(red: 0.74, green: 0.75, blue: 0.78).opacity(0.38),
          ],
        startPoint: .top,
        endPoint: .bottom
      )
    }
    .clipped()
    .opacity(isActive ? intensity : 0)
    .allowsHitTesting(false)
    .onAppear {
      baseKey = artworkKey
    }
    .onDisappear {
      transitionTask?.cancel()
    }
    .onChange(of: artworkKey) { oldValue, newValue in
      guard oldValue != newValue else { return }
      transitionTask?.cancel()

      guard let newValue else {
        overlayOpacity = 0
        overlayKey = nil
        return
      }

      if baseKey == nil {
        baseKey = newValue
        return
      }

      overlayKey = newValue
      overlayOpacity = 0

      if reduceMotion {
        baseKey = newValue
        overlayKey = nil
        overlayOpacity = 0
      } else {
        withAnimation(.easeInOut(duration: 0.45)) {
          overlayOpacity = 1
        }
        transitionTask = Task { @MainActor in
          try? await Task.sleep(for: .milliseconds(480))
          guard !Task.isCancelled else { return }
          baseKey = newValue
          overlayKey = nil
          overlayOpacity = 0
        }
      }
    }
    .animation(
      reduceMotion ? nil : .easeOut(duration: isActive ? 0.20 : 0.12),
      value: isActive
    )
  }

  @ViewBuilder
  private func blurredLayer(key: String) -> some View {
    ArtworkView(
      artworkKey: key,
      size: 520,
      cornerRadius: 0
    )
    .scaleEffect(1.38)
    .blur(radius: 42)
    .saturation(1.22)
  }
}

private struct CompactTransportSkipButton: View {
  enum Direction {
    case previous
    case next
  }

  let title: String
  let direction: Direction
  var font: Font = .system(size: 14, weight: .semibold)
  var foreground: Color = .primary
  let width: CGFloat
  let height: CGFloat
  let action: () -> Void

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isHovered = false
  @State private var slideOffset: CGFloat = 0

  private var iconName: String {
    direction == .next ? "forward.fill" : "backward.fill"
  }

  private var sign: CGFloat {
    direction == .next ? 1 : -1
  }

  var body: some View {
    Button {
      action()
      triggerSlide()
    } label: {
      Image(systemName: iconName)
        .font(font)
        .foregroundStyle(foreground)
        .offset(x: reduceMotion ? 0 : slideOffset)
        .frame(width: width, height: height)
        .contentShape(Circle())
    }
    .buttonStyle(
      CompactDockIconButtonStyle(
        isHovered: isHovered,
        reduceMotion: reduceMotion
      )
    )
    .onHover { isHovered = $0 }
    .animation(TimbreMotion.microInteraction(reduceMotion: reduceMotion), value: isHovered)
    .accessibilityLabel(title)
    .help(title)
  }

  private func triggerSlide() {
    guard !reduceMotion else {
      slideOffset = 0
      return
    }
    withAnimation(.easeOut(duration: 0.11)) {
      slideOffset = sign * 4.5
    } completion: {
      withAnimation(.spring(response: 0.28, dampingFraction: 0.76)) {
        slideOffset = 0
      }
    }
  }
}

private struct CompactDockIconButtonStyle: ButtonStyle {
  let isHovered: Bool
  let reduceMotion: Bool

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .background(
        backgroundColor(isPressed: configuration.isPressed),
        in: Circle()
      )
      .scaleEffect(!reduceMotion && configuration.isPressed ? 0.92 : 1.0)
      .animation(
        reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.72),
        value: configuration.isPressed
      )
  }

  private func backgroundColor(isPressed: Bool) -> Color {
    if isPressed {
      return Color.primary.opacity(0.18)
    }
    if isHovered {
      return Color.primary.opacity(0.09)
    }
    return .clear
  }
}

private struct MiniVolumePopoverPill: View {
  let volume: Float
  let isMuted: Bool
  let reduceMotion: Bool
  let onToggleMute: () -> Void
  let onChangeVolume: (Double) -> Void
  let onDismiss: () -> Void

  @Environment(\.colorScheme) private var colorScheme
  @State private var isHovered = false
  @State private var isDragging = false
  @State private var dragFraction: Double = 0
  @State private var dismissTask: Task<Void, Never>? = nil

  private var effectiveVolume: Double {
    if isDragging {
      return min(max(dragFraction, 0), 1)
    }
    return Double(isMuted ? 0 : min(max(volume, 0), 1))
  }

  private var speakerIcon: String {
    if isMuted || effectiveVolume <= 0.001 { return "speaker.slash.fill" }
    if effectiveVolume < 0.34 { return "speaker.wave.1.fill" }
    if effectiveVolume < 0.67 { return "speaker.wave.2.fill" }
    return "speaker.wave.3.fill"
  }

  var body: some View {
    let shape = Capsule()

    HStack(spacing: 4) {
      Button(action: onToggleMute) {
        Image(systemName: speakerIcon)
          .font(.system(size: 11, weight: .semibold))
          .foregroundStyle(.primary.opacity(0.88))
          .frame(width: 22, height: 22)
          .contentShape(Circle())
      }
      .buttonStyle(.plain)
      .help(isMuted ? L10n.tr("Unmute") : L10n.tr("Mute"))
      .accessibilityLabel(isMuted ? L10n.tr("Unmute") : L10n.tr("Mute"))

      GeometryReader { geo in
        let width = max(geo.size.width, 1)
        let fillWidth = width * effectiveVolume
        let trackHeight: CGFloat = isDragging ? 5 : 3.5

        ZStack(alignment: .leading) {
          Capsule()
            .fill(Color.primary.opacity(0.16))
            .frame(height: trackHeight)

          Capsule()
            .fill(Color.primary.opacity(isDragging ? 0.96 : 0.85))
            .frame(width: fillWidth, height: trackHeight)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .contentShape(Rectangle())
        .gesture(
          DragGesture(minimumDistance: 0)
            .onChanged { gesture in
              dismissTask?.cancel()
              isDragging = true
              let fraction = min(max(gesture.location.x / width, 0), 1)
              dragFraction = fraction
              onChangeVolume(fraction)
            }
            .onEnded { gesture in
              let fraction = min(max(gesture.location.x / width, 0), 1)
              dragFraction = fraction
              onChangeVolume(fraction)
              isDragging = false
              if !isHovered {
                scheduleDismiss()
              }
            }
        )
      }
      .frame(width: 48, height: 22)
    }
    .padding(.leading, 2)
    .padding(.trailing, 6)
    .frame(height: 26)
    .background {
      let fill: Color =
        colorScheme == .dark
        ? Color.white.opacity(0.14)
        : Color.black.opacity(0.08)
      ZStack {
        shape.fill(.regularMaterial)
        shape.fill(fill)
      }
      .overlay {
        shape.strokeBorder(Color.primary.opacity(0.16), lineWidth: 0.6)
      }
    }
    .contentShape(shape)
    .onHover { hovering in
      isHovered = hovering
      if hovering {
        dismissTask?.cancel()
      } else if !isDragging {
        scheduleDismiss()
      }
    }
    .onAppear {
      scheduleDismiss(delay: 1.6)
    }
    .onDisappear {
      dismissTask?.cancel()
    }
  }

  private func scheduleDismiss(delay: TimeInterval = 0.5) {
    dismissTask?.cancel()
    dismissTask = Task {
      try? await Task.sleep(for: .seconds(delay))
      guard !Task.isCancelled, !isHovered, !isDragging else { return }
      await MainActor.run {
        onDismiss()
      }
    }
  }
}

private struct MiniPlayerHeaderDragHandle: NSViewRepresentable {
  func makeNSView(context: Context) -> NSView {
    HeaderDragCatcherView()
  }

  func updateNSView(_ nsView: NSView, context: Context) {}

  private final class HeaderDragCatcherView: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
      true
    }

    override func mouseDown(with event: NSEvent) {
      window?.performDrag(with: event)
    }
  }
}

private struct ProgressBarTrack: NSViewRepresentable {
  let fraction: Double
  let isEnabled: Bool
  let onScrubChanged: (Double, Bool) -> Void
  let onScrubEnded: (Double) -> Void

  func makeNSView(context: Context) -> ProgressLayerView {
    let view = ProgressLayerView()
    view.fraction = fraction
    view.isEnabled = isEnabled
    view.onScrubChanged = onScrubChanged
    view.onScrubEnded = onScrubEnded
    return view
  }

  func updateNSView(_ nsView: ProgressLayerView, context: Context) {
    nsView.isEnabled = isEnabled
    nsView.onScrubChanged = onScrubChanged
    nsView.onScrubEnded = onScrubEnded
    if !nsView.isDragging {
      nsView.fraction = fraction
    }
  }
}

private final class ProgressLayerView: NSView {
  private let trackLayer = CALayer()
  private let fillLayer = CALayer()
  private var trackingArea: NSTrackingArea?

  var onScrubChanged: ((Double, Bool) -> Void)?
  var onScrubEnded: ((Double) -> Void)?
  private(set) var isDragging = false
  private var isHovered = false

  var isEnabled: Bool = true {
    didSet {
      if !isEnabled {
        isHovered = false
      }
      needsLayout = true
    }
  }

  var fraction: Double = 0 {
    didSet {
      let clamped = min(max(fraction, 0), 1)
      if abs(oldValue - clamped) > 0.0001 {
        needsLayout = true
      }
    }
  }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    layer = CALayer()
    layer?.masksToBounds = false

    layer?.addSublayer(trackLayer)
    layer?.addSublayer(fillLayer)
    applyColors()
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let trackingArea {
      removeTrackingArea(trackingArea)
    }
    let area = NSTrackingArea(
      rect: bounds,
      options: [.mouseEnteredAndExited, .activeInKeyWindow],
      owner: self,
      userInfo: nil
    )
    addTrackingArea(area)
    trackingArea = area
  }

  override func mouseEntered(with event: NSEvent) {
    guard isEnabled else { return }
    isHovered = true
    applyColors()
    needsLayout = true
  }

  override func mouseExited(with event: NSEvent) {
    isHovered = false
    applyColors()
    needsLayout = true
  }

  private func applyColors() {
    let active = isEnabled && (isHovered || isDragging)
    trackLayer.backgroundColor = NSColor.labelColor.withAlphaComponent(active ? 0.16 : 0.12).cgColor
    fillLayer.backgroundColor = NSColor.labelColor.withAlphaComponent(active ? 0.90 : 0.55).cgColor
  }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
    true
  }

  override func mouseDown(with event: NSEvent) {
    guard isEnabled else { return }
    isDragging = true
    applyColors()
    let f = fractionForEvent(event)
    fraction = f
    onScrubChanged?(f, true)
  }

  override func mouseDragged(with event: NSEvent) {
    guard isEnabled, isDragging else { return }
    let f = fractionForEvent(event)
    fraction = f
    onScrubChanged?(f, true)
  }

  override func mouseUp(with event: NSEvent) {
    guard isEnabled, isDragging else { return }
    let f = fractionForEvent(event)
    fraction = f
    isDragging = false
    applyColors()
    onScrubEnded?(f)
  }

  private func fractionForEvent(_ event: NSEvent) -> Double {
    let pt = convert(event.locationInWindow, from: nil)
    let width = max(bounds.width, 1)
    return min(max(pt.x / width, 0), 1)
  }

  override func layout() {
    super.layout()
    applyColors()

    CATransaction.begin()
    CATransaction.setDisableActions(true)

    let active = isEnabled && (isHovered || isDragging)
    let barHeight: CGFloat = active ? 5 : 4
    let y = (bounds.height - barHeight) / 2
    let barRect = CGRect(x: 0, y: y, width: bounds.width, height: barHeight)
    let radius = barHeight / 2

    trackLayer.frame = barRect
    trackLayer.cornerRadius = radius

    let clamped = min(max(fraction, 0), 1)
    let fillWidth = bounds.width * clamped
    fillLayer.frame = CGRect(x: 0, y: y, width: fillWidth > 0.5 ? fillWidth : 0, height: barHeight)
    fillLayer.cornerRadius = radius

    CATransaction.commit()
  }
}

@MainActor
private final class MiniPlayerAnchorController {
  weak var window: NSWindow?
  var lockedTopY: CGFloat?
  var isTransitioning = false
  var isProgrammaticAnimating = false

  func currentWindowTopY() -> CGFloat? {
    window?.frame.maxY
  }

  func beginTransition(lockedTopY: CGFloat?) {
    self.lockedTopY = lockedTopY ?? window?.frame.maxY
    self.isTransitioning = true
  }

  func animateWindowHeight(
    to targetHeight: CGFloat,
    minWidth: CGFloat,
    maxWidth: CGFloat,
    duration: TimeInterval,
    completion: (() -> Void)? = nil
  ) {
    guard let window else {
      completion?()
      return
    }
    let topY = lockedTopY ?? window.frame.maxY
    lockedTopY = topY
    isTransitioning = true
    isProgrammaticAnimating = true

    let lowH = min(window.frame.height, targetHeight)
    let highH = max(window.frame.height, targetHeight)
    window.minSize = NSSize(width: minWidth, height: lowH)
    window.maxSize = NSSize(width: maxWidth, height: highH)

    var targetFrame = window.frame
    targetFrame.size.height = targetHeight
    targetFrame.origin.y = topY - targetHeight

    if duration <= 0.001 {
      window.setFrame(targetFrame, display: true, animate: false)
      isProgrammaticAnimating = false
      completion?()
      return
    }

    NSAnimationContext.runAnimationGroup(
      { context in
        context.duration = duration
        context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
        context.allowsImplicitAnimation = true
        window.animator().setFrame(targetFrame, display: true)
      },
      completionHandler: { [weak self] in
        Task { @MainActor in
          guard let self else { return }
          if let win = self.window, let pinnedTop = self.lockedTopY {
            var finalFrame = win.frame
            if abs(finalFrame.maxY - pinnedTop) > 0.5 || abs(finalFrame.height - targetHeight) > 0.5
            {
              finalFrame.size.height = targetHeight
              finalFrame.origin.y = pinnedTop - targetHeight
              win.setFrame(finalFrame, display: false, animate: false)
            }
          }
          self.isProgrammaticAnimating = false
          completion?()
        }
      })
  }

  func endTransition() {
    self.isTransitioning = false
    self.isProgrammaticAnimating = false
    self.lockedTopY = nil
  }
}

private struct MiniPlayerTopAnchorWindowSync: NSViewRepresentable {
  let controller: MiniPlayerAnchorController
  let isExpanded: Bool
  let isTransitioning: Bool
  let pinnedTopY: CGFloat?
  let minWidth: CGFloat
  let maxWidth: CGFloat
  let collapsedHeight: CGFloat
  let minExpandedHeight: CGFloat
  let maxExpandedHeight: CGFloat
  let onWindowHeightChange: (CGFloat, Bool) -> Void

  func makeCoordinator() -> Coordinator {
    Coordinator(controller: controller, onWindowHeightChange: onWindowHeightChange)
  }

  func makeNSView(context: Context) -> NSView {
    let view = NSView()
    DispatchQueue.main.async {
      if let window = view.window {
        context.coordinator.attach(to: window)
        applyConstraints(to: window)
      }
    }
    return view
  }

  func updateNSView(_ nsView: NSView, context: Context) {
    context.coordinator.onWindowHeightChange = onWindowHeightChange
    controller.isTransitioning = isTransitioning
    if let pinnedTopY {
      controller.lockedTopY = pinnedTopY
    }
    DispatchQueue.main.async {
      if let window = nsView.window {
        context.coordinator.attach(to: window)
        applyConstraints(to: window)
      }
    }
  }

  private func applyConstraints(to window: NSWindow) {
    window.styleMask.insert(.resizable)
    window.contentView?.autoresizingMask = [.width, .height]
    guard !controller.isProgrammaticAnimating else { return }
    let targetMinHeight =
      isTransitioning ? collapsedHeight : (isExpanded ? minExpandedHeight : collapsedHeight)
    let targetMaxHeight =
      isTransitioning ? maxExpandedHeight : (isExpanded ? maxExpandedHeight : collapsedHeight)
    if abs(window.minSize.height - targetMinHeight) > 0.5
      || abs(window.minSize.width - minWidth) > 0.5
    {
      window.minSize = NSSize(width: minWidth, height: targetMinHeight)
    }
    if abs(window.maxSize.height - targetMaxHeight) > 0.5
      || abs(window.maxSize.width - maxWidth) > 0.5
    {
      window.maxSize = NSSize(width: maxWidth, height: targetMaxHeight)
    }
  }

  @MainActor
  final class Coordinator: NSObject {
    private let controller: MiniPlayerAnchorController
    var onWindowHeightChange: (CGFloat, Bool) -> Void
    private weak var observedWindow: NSWindow?
    private var resizeObserver: NSObjectProtocol?
    private var pinnedTopY: CGFloat?
    private var isAdjustingFrame = false

    init(
      controller: MiniPlayerAnchorController,
      onWindowHeightChange: @escaping (CGFloat, Bool) -> Void
    ) {
      self.controller = controller
      self.onWindowHeightChange = onWindowHeightChange
    }

    func attach(to window: NSWindow) {
      controller.window = window
      let pinned = UserDefaults.standard.bool(forKey: "miniPlayerAlwaysOnTop")
      let targetLevel: NSWindow.Level = pinned ? .floating : .normal
      if window.level != targetLevel {
        window.level = targetLevel
      }
      window.isOpaque = false
      window.backgroundColor = .clear
      window.titlebarAppearsTransparent = true
      window.contentView?.autoresizingMask = [.width, .height]
      guard observedWindow !== window else { return }
      if let resizeObserver {
        NotificationCenter.default.removeObserver(resizeObserver)
      }
      observedWindow = window
      pinnedTopY = window.frame.maxY
      onWindowHeightChange(window.frame.height, false)
      resizeObserver = NotificationCenter.default.addObserver(
        forName: NSWindow.didResizeNotification,
        object: window,
        queue: .main
      ) { [weak self, weak window] _ in
        MainActor.assumeIsolated {
          guard let self, let window, !self.isAdjustingFrame else { return }
          if self.controller.isProgrammaticAnimating {
            return
          }
          let isUserDragging = NSEvent.pressedMouseButtons != 0
          self.onWindowHeightChange(window.frame.height, isUserDragging)
          if isUserDragging {
            self.pinnedTopY = window.frame.maxY
            return
          }
          let targetTop = self.controller.lockedTopY ?? self.pinnedTopY
          if let targetTop {
            var frame = window.frame
            let tolerance: CGFloat = self.controller.isTransitioning ? 2.5 : 1.5
            if abs(frame.maxY - targetTop) > tolerance {
              self.isAdjustingFrame = true
              frame.origin.y = targetTop - frame.size.height
              window.setFrame(frame, display: false, animate: false)
              self.isAdjustingFrame = false
            }
            if !self.controller.isTransitioning {
              self.pinnedTopY = window.frame.maxY
            }
          } else {
            self.pinnedTopY = window.frame.maxY
          }
        }
      }
    }

    deinit {
      if let resizeObserver {
        NotificationCenter.default.removeObserver(resizeObserver)
      }
    }
  }
}

private struct CompactArtworkContextMenuItems: View {
  let track: Track

  @Environment(PlayerController.self) private var player
  @Environment(LibraryStore.self) private var library
  @Environment(QueueStore.self) private var queues
  @Environment(\.toastManager) private var toastManager

  var body: some View {
    let isFav = library.isFavourite(track.id)
    let activeQueueID = queues.activeID
    let otherQueues = queues.queues.filter { $0.id != activeQueueID }

    Button {
      player.playNext([track.id])
      toastManager.show(L10n.tr("Playing Next"))
    } label: {
      Label(L10n.tr("Play Next"), systemImage: "text.line.first.and.arrowtriangle.forward")
    }

    Menu {
      ForEach(otherQueues) { queue in
        Button {
          queues.update(queue.id) { $0.append([track.id]) }
          toastManager.show(L10n.tr("Added to Queue"))
        } label: {
          Label(L10n.displayQueueName(queue.name), systemImage: "music.note.list")
        }
      }
      if otherQueues.isEmpty {
        Text(L10n.tr("No Other Queues"))
      }
    } label: {
      Label(L10n.tr("Add to Other Queues"), systemImage: "rectangle.stack.badge.plus")
    }

    Button {
      let _ = queues.addQueue(
        name: track.title,
        trackIDs: [track.id],
        startAt: 0,
        activate: true
      )
      toastManager.show(L10n.tr("Playing in New Queue"))
    } label: {
      Label(L10n.tr("Play in New Queue"), systemImage: "plus.rectangle.on.folder")
    }

    if let url = library.url(for: track) {
      Button {
        NSWorkspace.shared.activateFileViewerSelecting([url])
      } label: {
        Label(L10n.tr("Show in Finder"), systemImage: "folder")
      }
    }

    Divider()

    Button {
      library.toggleFavourite(track.id)
    } label: {
      Label(
        isFav ? L10n.tr("Remove from Favourites") : L10n.tr("Add to Favourites"),
        systemImage: isFav ? "heart.slash" : "heart"
      )
    }

    if let activeQueue = queues.active,
      let idx = activeQueue.trackIDs.firstIndex(of: track.id)
    {
      Divider()
      Button(role: .destructive) {
        queues.updateActive { $0.remove(at: idx) }
      } label: {
        Label(L10n.tr("Remove from Queue"), systemImage: "minus.circle")
      }
    }
  }
}

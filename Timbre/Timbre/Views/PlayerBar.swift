import SwiftUI

struct PlayerBar: View {
  static let volumeControlsMinWidth: CGFloat = 560

  static let maxBarWidth: CGFloat = 680

  static func showsVolumeControls(forWidth width: CGFloat) -> Bool {
    width >= volumeControlsMinWidth
  }

  @Binding var sidePanel: SidePanel?
  let onOpen: () -> Void
  var onOpenMiniPlayer: (() -> Void)? = nil
  @Environment(AppModel.self) private var appModel
  @Environment(PlayerController.self) private var player
  @Environment(QueueStore.self) private var queues
  @Environment(LibraryStore.self) private var library
  @Environment(\.themeManager) private var themeManager
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.openWindow) private var openWindow
  @Environment(\.miniPlayerToggleHandler) private var miniPlayerToggleHandler
  @State private var containerWidth: CGFloat = 0
  @State private var trackColumnWidth: CGFloat = 0
  @State private var isArtworkHovered = false
  @State private var isTrackHovered = false
  @State private var isMoreHovered = false
  @State private var isMoreMenuOpen = false
  @State private var isVolumeExpanded = false
  @State private var isPanelToggleHovered = false
  @State private var didLongPressClosePanel = false
  @State private var lastSidePanel: SidePanel = .lyrics

  private static let sidebarMatchingIconFont: Font = .system(size: 16, weight: .regular)
  private static let transportSideIconFont: Font = .system(size: 12, weight: .medium)
  private static let previousIconFont: Font = .system(size: 14, weight: .semibold)
  private static let playPauseIconFont: Font = .system(size: 22, weight: .semibold)
  private static let nextIconFont: Font = .system(size: 14, weight: .semibold)

  private var isCompactDetail: Bool {
    containerWidth > 0 && containerWidth < Self.volumeControlsMinWidth
  }

  private var canShowVolume: Bool {
    containerWidth == 0 || Self.showsVolumeControls(forWidth: containerWidth)
  }

  var body: some View {
    let track = player.currentTrack
    let pillShape = Capsule()

    HStack(spacing: isCompactDetail ? 8 : 12) {
      transport
        .fixedSize(horizontal: true, vertical: false)
        .disabled(track == nil)
        .zIndex(2)

      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: isCompactDetail ? 8 : 10) {
          Button(action: onOpen) {
            let baseSize: CGFloat = 34
            let hoverSize: CGFloat = 38
            let activeSize: CGFloat =
              (!reduceMotion && isArtworkHovered && track != nil) ? hoverSize : baseSize
            let activeRadius: CGFloat = (isArtworkHovered && track != nil) ? 7 : 5.5

            ZStack {
              ArtworkView(
                artworkKey: track?.artworkKey,
                size: activeSize
              )
              .frame(width: activeSize, height: activeSize)

              if isArtworkHovered && track != nil {
                Color.black.opacity(0.34)

                Image(systemName: "arrow.up.left.and.arrow.down.right")
                  .font(.system(size: 13, weight: .semibold))
                  .foregroundStyle(.white)
                  .shadow(color: .black.opacity(0.45), radius: 2, x: 0, y: 1)
                  .scaleEffect(reduceMotion ? 1.0 : 1.05)
                  .transition(.opacity.combined(with: .scale(scale: 0.85)))
              }
            }
            .frame(width: activeSize, height: activeSize)
            .clipShape(RoundedRectangle(cornerRadius: activeRadius, style: .continuous))
            .shadow(color: .clear, radius: 0)
            .contentShape(RoundedRectangle(cornerRadius: activeRadius, style: .continuous))
            .frame(width: hoverSize, height: hoverSize, alignment: .center)
            .id(track?.id)
            .transition(.opacity)
            .animation(TimbreMotion.contentChange(reduceMotion: reduceMotion), value: track?.id)
          }
          .buttonStyle(.plain)
          .disabled(track == nil)
          .onHover { hovering in
            guard track != nil else {
              isArtworkHovered = false
              return
            }
            withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.76)) {
              isArtworkHovered = hovering
            }
          }
          .onChange(of: track?.id) { _, newID in
            if newID == nil {
              isArtworkHovered = false
            }
          }
          .help(L10n.tr("Open Now Playing"))
          .accessibilityLabel(L10n.tr("Open Now Playing"))
          .contextMenu {
            if let track {
              TrackMenuItems(ids: [track.id], favouriteID: track.id)
            }
          }

          VStack(alignment: .leading, spacing: 0) {
            let titleText = track?.title ?? L10n.tr("Not Playing")
            let subtitle = subtitleText(for: track)
            let fadeWidth: CGFloat = isCompactDetail ? 16 : 22

            HStack(spacing: 4) {
              MarqueeText(
                text: titleText,
                font: .headline.weight(.semibold),
                speed: 32,
                pauseDuration: 1.8,
                spacing: 36,
                isPaused: !player.isPlaying,
                resetKey: track?.id,
                syncGroup: "player-bar-track-info",
                syncOrder: 0
              )
              .frame(height: 16, alignment: .leading)
              .contentTransition(.opacity)
              .trackInfoOverflowFadeMask(
                text: titleText,
                font: .headline.weight(.semibold),
                trailingFadeWidth: fadeWidth
              )

              if let track {
                let isFav = library.isFavourite(track.id)
                if isFav || isTrackHovered {
                  favouriteButton(for: track, isFavourite: isFav)
                }
              }
            }
            .frame(height: 16, alignment: .leading)

            MarqueeText(
              text: subtitle,
              font: .subheadline,
              speed: 32,
              pauseDuration: 1.8,
              spacing: 36,
              isPaused: !player.isPlaying,
              resetKey: track?.id,
              syncGroup: "player-bar-track-info",
              syncOrder: 1
            )
            .frame(height: 14, alignment: .leading)
            .contentTransition(.opacity)
            .trackInfoOverflowFadeMask(
              text: subtitle,
              font: .subheadline,
              trailingFadeWidth: fadeWidth
            )
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .animation(TimbreMotion.contentChange(reduceMotion: reduceMotion), value: track?.id)
          .onHover { isTrackHovered = $0 }
        }
        .padding(.vertical, 1)

        FloatingProgressBar(
          currentTime: player.currentTime,
          duration: player.duration,
          isEnabled: track != nil,
          reduceMotion: reduceMotion,
          onSeek: { newTime in
            player.seek(to: newTime)
          }
        )
        .disabled(track == nil)
      }
      .frame(
        minWidth: isVolumeExpanded ? nil : 90,
        maxWidth: isVolumeExpanded ? (trackColumnWidth > 0 ? trackColumnWidth : 360) : 360,
        alignment: .leading
      )
      .frame(
        width: isVolumeExpanded && trackColumnWidth > 0 ? trackColumnWidth : nil,
        alignment: .leading
      )
      .onGeometryChange(for: CGFloat.self) {
        $0.size.width
      } action: { width in
        if !isVolumeExpanded && width > 0 {
          trackColumnWidth = width
        }
      }

      HStack(spacing: 2) {
        Group {
          if let track {
            MoreMenuButton(
              trackID: track.id,
              font: Self.sidebarMatchingIconFont,
              size: isCompactDetail ? 28 : 30,
              reduceMotion: reduceMotion
            )
          }

          lyricsAndQueueToggle
          miniPlayerButton
        }
        .opacity(isVolumeExpanded ? 0 : 1)
        .allowsHitTesting(!isVolumeExpanded)
        .accessibilityHidden(isVolumeExpanded)

        volumeControls
      }
      .fixedSize(horizontal: true, vertical: false)
    }
    .padding(.horizontal, isCompactDetail ? 12 : 16)
    .padding(.vertical, 7)
    .frame(maxWidth: Self.maxBarWidth)
    .background {
      floatingBackground(in: pillShape)
        .allowsHitTesting(false)
    }
    .overlay(alignment: .trailing) {
      if isVolumeExpanded {
        OverlayVolumePill(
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
            withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.84)) {
              isVolumeExpanded = false
            }
          }
        )
        .padding(.trailing, isCompactDetail ? 6 : 8)
        .transition(.scale(scale: 0.92, anchor: .trailing).combined(with: .opacity))
        .zIndex(20)
      }
    }
    .onChange(of: canShowVolume) { _, allowed in
      if !allowed && isVolumeExpanded {
        isVolumeExpanded = false
      }
    }
    .onChange(of: sidePanel) { _, newValue in
      if let newValue {
        lastSidePanel = newValue
      } else {
        didLongPressClosePanel = false
      }
    }
    .onDisappear {
      didLongPressClosePanel = false
    }
    .shadow(color: .black.opacity(0.06), radius: 8, x: 0, y: 0)
    .frame(minWidth: 0, maxWidth: .infinity)
    .padding(.horizontal, isCompactDetail ? 8 : 16)
    .padding(.bottom, 14)
    .onGeometryChange(for: CGFloat.self) {
      $0.size.width
    } action: {
      containerWidth = $0
    }
  }

  @ViewBuilder
  private func favouriteButton(for track: Track, isFavourite: Bool) -> some View {
    Button {
      library.toggleFavourite(track.id)
    } label: {
      Image(systemName: isFavourite ? "heart.fill" : "heart")
        .font(.system(size: 9, weight: .semibold))
        .foregroundStyle(isFavourite ? themeManager.accentColor : .secondary)
        .frame(width: 16, height: 16)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .help(isFavourite ? L10n.tr("Remove from Favourites") : L10n.tr("Add to Favourites"))
    .accessibilityLabel(
      isFavourite ? L10n.tr("Remove from Favourites") : L10n.tr("Add to Favourites"))
  }

  @ViewBuilder
  private func floatingBackground(in shape: Capsule) -> some View {
    if #available(macOS 26.0, *) {
      if themeManager.isWindowTranslucent {
        Color.clear
          .background(.ultraThinMaterial, in: shape)
          .opacity(max(0.55, themeManager.effectiveBackgroundOpacity))
          .overlay {
            shape.strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.8)
          }
      } else {
        Color.clear
          .glassEffect(.regular, in: shape)
          .overlay {
            shape.strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.8)
          }
      }
    } else {
      Color.clear
        .background(.ultraThinMaterial, in: shape)
        .overlay {
          shape.strokeBorder(Color.primary.opacity(0.16), lineWidth: 0.8)
        }
    }
  }

  private func subtitleText(for track: Track?) -> String {
    guard let track else {
      return L10n.tr("Pick a song from your library")
    }
    let artist = L10n.displayArtist(track.artist)
    let mirror = Mirror(reflecting: track)
    if let album = mirror.children.first(where: { $0.label == "album" || $0.label == "albumTitle" }
    )?.value as? String,
      !album.isEmpty
    {
      return "\(artist) — \(album)"
    }
    return artist
  }

  private var volumeControls: some View {
    let effectiveVolume = Double(player.isMuted ? 0 : min(max(player.volume, 0), 1))
    let speakerIcon: String = {
      if player.isMuted || effectiveVolume <= 0.001 { return "speaker.slash.fill" }
      if effectiveVolume < 0.34 { return "speaker.wave.1.fill" }
      if effectiveVolume < 0.67 { return "speaker.wave.2.fill" }
      return "speaker.wave.3.fill"
    }()

    return DockIconButton(
      title: L10n.tr("Volume"),
      systemImage: speakerIcon,
      font: Self.sidebarMatchingIconFont,
      foreground: .primary,
      isSelected: isVolumeExpanded,
      width: isCompactDetail ? 28 : 30,
      height: isCompactDetail ? 28 : 30
    ) {
      withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.84)) {
        isVolumeExpanded = true
      }
    }
    .opacity(isVolumeExpanded ? 0 : 1)
    .padding(.leading, 2)
  }

  private var transport: some View {
    let queue = queues.active
    let isShuffleOn = queue?.shuffle ?? false
    let repeatMode = queue?.repeatMode ?? .off
    let outerSpacing: CGFloat = isCompactDetail ? 4 : 6
    let stepToPlaySpacing: CGFloat = isCompactDetail ? 0 : 2
    let sideButtonWidth: CGFloat = isCompactDetail ? 26 : 28
    let previousButtonWidth: CGFloat = isCompactDetail ? 28 : 30
    let playPauseButtonWidth: CGFloat = isCompactDetail ? 36 : 38
    let nextButtonWidth: CGFloat = isCompactDetail ? 28 : 30
    return HStack(spacing: outerSpacing) {
      DockIconButton(
        title: L10n.tr("Shuffle"),
        systemImage: "shuffle",
        font: Self.transportSideIconFont,
        foreground: isShuffleOn ? themeManager.accentColor : .secondary,
        isSelected: isShuffleOn,
        width: sideButtonWidth,
        height: sideButtonWidth
      ) {
        withAnimation(TimbreMotion.symbolToggle(reduceMotion: reduceMotion)) {
          player.toggleShuffle()
        }
      }
      .disabled(queue == nil)

      HStack(spacing: stepToPlaySpacing) {
        TransportSkipButton(
          title: L10n.tr("Previous"),
          direction: .previous,
          font: Self.previousIconFont,
          foreground: .primary,
          width: previousButtonWidth,
          height: previousButtonWidth
        ) {
          player.previous()
        }
        .disabled(queue == nil)

        DockIconButton(
          title: L10n.tr("Play or Pause"),
          systemImage: player.isPlaying ? "pause.fill" : "play.fill",
          font: Self.playPauseIconFont,
          foreground: .primary,
          width: playPauseButtonWidth,
          height: playPauseButtonWidth
        ) {
          player.togglePlayPause()
        }
        .contentTransition(.symbolEffect(.replace))
        .animation(TimbreMotion.symbolToggle(reduceMotion: reduceMotion), value: player.isPlaying)

        TransportSkipButton(
          title: L10n.tr("Next"),
          direction: .next,
          font: Self.nextIconFont,
          foreground: .primary,
          width: nextButtonWidth,
          height: nextButtonWidth
        ) {
          player.next()
        }
        .disabled(queue == nil)
      }

      DockIconButton(
        title: L10n.tr("Repeat"),
        systemImage: repeatMode == .one ? "repeat.1" : "repeat",
        font: Self.transportSideIconFont,
        foreground: repeatMode == .off ? .secondary : themeManager.accentColor,
        isSelected: repeatMode != .off,
        width: sideButtonWidth,
        height: sideButtonWidth
      ) {
        withAnimation(TimbreMotion.symbolToggle(reduceMotion: reduceMotion)) {
          player.cycleRepeat()
        }
      }
      .disabled(queue == nil)
      .contentTransition(.symbolEffect(.replace))
    }
    .frame(height: 38)
  }

  private var lyricsAndQueueToggle: some View {
    let activePanel = sidePanel ?? lastSidePanel
    let isPanelOpen = sidePanel != nil
    let iconName: String = {
      if activePanel == .lyrics {
        return isPanelOpen ? "quote.bubble.fill" : "quote.bubble"
      }
      return "list.bullet"
    }()
    let helpText: String = {
      if !isPanelOpen {
        return L10n.tr("Lyrics & Queue")
      }
      let nextTitle = activePanel == .lyrics ? L10n.tr("Queue") : L10n.tr("Lyrics")
      return "\(L10n.tr("Switch to %@", nextTitle)) · \(L10n.tr("Long press to close"))"
    }()
    let size: CGFloat = isCompactDetail ? 28 : 30

    return Button {
      if didLongPressClosePanel {
        didLongPressClosePanel = false
        return
      }
      let targetPanel: SidePanel
      if let current = sidePanel {
        targetPanel = current == .lyrics ? .queue : .lyrics
      } else {
        targetPanel = lastSidePanel
      }
      setSidePanel(targetPanel)
    } label: {
      Image(systemName: iconName)
        .font(Self.sidebarMatchingIconFont)
        .foregroundStyle(isPanelOpen ? themeManager.accentColor : .primary)
        .frame(width: size, height: size)
        .contentShape(Circle())
    }
    .buttonStyle(
      DockIconButtonStyle(
        isHovered: isPanelToggleHovered,
        reduceMotion: reduceMotion
      )
    )
    .simultaneousGesture(
      LongPressGesture(minimumDuration: 0.45)
        .onEnded { _ in
          guard sidePanel != nil else { return }
          didLongPressClosePanel = true
          setSidePanel(nil)
        }
    )
    .onHover { isPanelToggleHovered = $0 }
    .contentTransition(.symbolEffect(.replace))
    .animation(TimbreMotion.symbolToggle(reduceMotion: reduceMotion), value: sidePanel)
    .accessibilityAddTraits(isPanelOpen ? .isSelected : [])
    .help(helpText)
  }

  private func setSidePanel(_ target: SidePanel?) {
    if reduceMotion {
      var transaction = Transaction()
      transaction.disablesAnimations = true
      withTransaction(transaction) {
        sidePanel = target
      }
    } else {
      sidePanel = target
    }
  }

  private var miniPlayerButton: some View {
    let isMiniPlayerOpen = appModel.isMiniPlayerVisible
    return DockIconButton(
      title: L10n.tr("Mini Player"),
      systemImage: isMiniPlayerOpen ? "pip.exit" : "pip.enter",
      font: Self.sidebarMatchingIconFont,
      foreground: isMiniPlayerOpen ? themeManager.accentColor : .primary,
      isSelected: isMiniPlayerOpen,
      width: isCompactDetail ? 28 : 30,
      height: isCompactDetail ? 28 : 30
    ) {
      if let miniPlayerToggleHandler {
        miniPlayerToggleHandler()
      } else if let onOpenMiniPlayer {
        onOpenMiniPlayer()
      } else {
        openWindow(id: "mini-player")
      }
    }
  }
}

struct TrackInfoOverflowFadeMaskModifier: ViewModifier {
  let text: String
  let font: Font
  let trailingFadeWidth: CGFloat

  func body(content: Content) -> some View {
    content.mask {
      GeometryReader { geo in
        let width = max(geo.size.width, 1)
        let textWidth = measuredTextWidth(text, font: font)
        let isTruncated = textWidth > width + 0.5

        if isTruncated {
          let trailStart = max(1 - trailingFadeWidth / width, 0.72)
          LinearGradient(
            stops: [
              .init(color: .black, location: 0),
              .init(color: .black, location: trailStart),
              .init(color: .clear, location: 1),
            ],
            startPoint: .leading,
            endPoint: .trailing
          )
        } else {
          Color.black
        }
      }
    }
  }

  private func measuredTextWidth(_ text: String, font: Font) -> CGFloat {
    let nsFont = resolvedNSFont(for: font)
    let attributes: [NSAttributedString.Key: Any] = [.font: nsFont]
    return (text as NSString).size(withAttributes: attributes).width
  }

  private func resolvedNSFont(for font: Font) -> NSFont {
    if font == .subheadline {
      return NSFont.preferredFont(forTextStyle: .subheadline)
    }
    if font == .body {
      return NSFont.preferredFont(forTextStyle: .body)
    }
    if font == .title2 {
      let base = NSFont.preferredFont(forTextStyle: .title2)
      return NSFont.systemFont(ofSize: base.pointSize, weight: .semibold)
    }
    let base = NSFont.preferredFont(forTextStyle: .headline)
    return NSFont.systemFont(ofSize: base.pointSize, weight: .semibold)
  }
}

extension View {
  func trackInfoOverflowFadeMask(
    text: String,
    font: Font,
    trailingFadeWidth: CGFloat = 22
  ) -> some View {
    modifier(
      TrackInfoOverflowFadeMaskModifier(
        text: text,
        font: font,
        trailingFadeWidth: trailingFadeWidth
      )
    )
  }
}

private struct OverlayVolumePill: View {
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
  @State private var dismissTask: Task<Void, Never>?

  private let sliderWidth: CGFloat = 66
  private let pillHeight: CGFloat = 40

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

    HStack(spacing: 5) {
      Button(action: onToggleMute) {
        Image(systemName: speakerIcon)
          .font(.system(size: 15, weight: .medium))
          .foregroundStyle(.primary)
          .frame(width: 30, height: 30)
          .contentShape(Circle())
      }
      .buttonStyle(.plain)
      .help(isMuted ? L10n.tr("Unmute") : L10n.tr("Mute"))
      .accessibilityLabel(isMuted ? L10n.tr("Unmute") : L10n.tr("Mute"))

      volumeSlider
        .frame(width: sliderWidth, height: 26)
    }
    .padding(.leading, 8)
    .padding(.trailing, 14)
    .frame(height: pillHeight)
    .background {
      pillBackground(in: shape)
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
      scheduleDismiss(delay: 1.4)
    }
    .onDisappear {
      dismissTask?.cancel()
    }
    .accessibilityLabel(L10n.tr("Volume"))
  }

  private func pillBackground(in shape: Capsule) -> some View {
    let fill: Color =
      colorScheme == .dark
      ? Color.white.opacity(0.11)
      : Color.black.opacity(0.065)

    return ZStack {
      shape.fill(.ultraThinMaterial).opacity(0.35)
      shape.fill(fill)
    }
  }

  private var volumeSlider: some View {
    GeometryReader { geo in
      let width = max(geo.size.width, 1)
      let fillWidth = width * effectiveVolume
      let trackHeight: CGFloat = isDragging ? 7 : 5

      ZStack(alignment: .leading) {
        Capsule()
          .fill(Color.primary.opacity(0.16))
          .frame(height: trackHeight)

        Capsule()
          .fill(Color.primary.opacity(isDragging ? 0.96 : 0.88))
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
  }

  private func scheduleDismiss(delay: TimeInterval = 0.45) {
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

private struct FloatingProgressBar: View {
  let currentTime: TimeInterval
  let duration: TimeInterval
  let isEnabled: Bool
  let reduceMotion: Bool
  let onSeek: (TimeInterval) -> Void

  @State private var isHovered = false
  @State private var isDragging = false
  @State private var scrubFraction: Double = 0

  private var safeDuration: TimeInterval {
    duration.isFinite && duration > 0 ? duration : 0
  }

  private var progressFraction: Double {
    if isDragging {
      return min(max(scrubFraction, 0), 1)
    }
    guard safeDuration > 0 else { return 0 }
    return min(max(currentTime / safeDuration, 0), 1)
  }

  private var activeTime: TimeInterval {
    progressFraction * safeDuration
  }

  private var remainingTime: TimeInterval {
    max(0, safeDuration - activeTime)
  }

  private var showsExpandedBar: Bool {
    isEnabled && (isHovered || isDragging)
  }

  private var trackHeight: CGFloat {
    showsExpandedBar ? 5 : 2.5
  }

  var body: some View {
    GeometryReader { geo in
      let width = max(geo.size.width, 1)
      let fillWidth = width * progressFraction

      ZStack(alignment: .leading) {
        Capsule()
          .fill(Color.primary.opacity(showsExpandedBar ? 0.16 : 0.12))
          .frame(height: trackHeight)

        Capsule()
          .fill(showsExpandedBar ? Color.primary.opacity(0.90) : Color.primary.opacity(0.55))
          .frame(width: fillWidth, height: trackHeight)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
      .contentShape(Rectangle())
      .onHover { hovering in
        guard isEnabled else {
          isHovered = false
          return
        }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.15)) {
          isHovered = hovering
        }
      }
      .gesture(
        DragGesture(minimumDistance: 0)
          .onChanged { value in
            guard isEnabled, safeDuration > 0 else { return }
            isDragging = true
            let fraction = min(max(value.location.x / width, 0), 1)
            scrubFraction = fraction
          }
          .onEnded { value in
            guard isEnabled, safeDuration > 0 else {
              isDragging = false
              return
            }
            let fraction = min(max(value.location.x / width, 0), 1)
            scrubFraction = fraction
            onSeek(fraction * safeDuration)
            isDragging = false
          }
      )
      .overlay(alignment: .leading) {
        if showsExpandedBar {
          Text(formatClock(activeTime))
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.primary)
            .fixedSize()
            .offset(x: -42)
            .allowsHitTesting(false)
            .transition(.opacity)
        }
      }
      .overlay(alignment: .trailing) {
        if showsExpandedBar {
          Text("-\(formatClock(remainingTime))")
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.primary)
            .fixedSize()
            .offset(x: 46)
            .allowsHitTesting(false)
            .transition(.opacity)
        }
      }
    }
    .frame(height: 6)
    .animation(
      reduceMotion ? nil : .easeInOut(duration: 0.15),
      value: showsExpandedBar
    )
  }

  private func formatClock(_ time: TimeInterval) -> String {
    guard time.isFinite, time > 0 else { return "0:00" }
    let total = Int(time.rounded(.down))
    let hours = total / 3600
    let minutes = (total % 3600) / 60
    let seconds = total % 60
    if hours > 0 {
      return String(format: "%d:%02d:%02d", hours, minutes, seconds)
    }
    return String(format: "%d:%02d", minutes, seconds)
  }
}

private struct TransportSkipButton: View {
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
      DockIconButtonStyle(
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

struct DockIconButton: View {
  let title: String
  let systemImage: String
  var font: Font = .system(size: 16, weight: .regular)
  var foreground: Color = .primary
  var isSelected: Bool = false
  let width: CGFloat
  let height: CGFloat
  let action: () -> Void

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isHovered = false

  var body: some View {
    Button(action: action) {
      Image(systemName: systemImage)
        .font(font)
        .foregroundStyle(foreground)
        .frame(width: width, height: height)
        .contentShape(Circle())
    }
    .buttonStyle(
      DockIconButtonStyle(
        isHovered: isHovered,
        reduceMotion: reduceMotion
      )
    )
    .onHover { isHovered = $0 }
    .animation(TimbreMotion.microInteraction(reduceMotion: reduceMotion), value: isHovered)
    .accessibilityLabel(title)
    .help(title)
  }
}

private struct DockIconButtonStyle: ButtonStyle {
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

private struct MoreMenuButton: View {
  let trackID: Track.ID
  let font: Font
  let size: CGFloat
  let reduceMotion: Bool

  @State private var isHovered = false
  @State private var isMenuPresented = false

  var body: some View {
    ZStack {
      Circle()
        .fill(backgroundColor)
        .frame(width: size, height: size)

      Menu {
        TrackMenuItems(ids: [trackID], favouriteID: trackID)
      } label: {
        Image(systemName: "ellipsis")
          .font(font)
          .foregroundStyle(.primary)
          .frame(width: size, height: size)
          .contentShape(Circle())
      }
      .menuIndicator(.hidden)
      .buttonStyle(.plain)
    }
    .scaleEffect(!reduceMotion && isMenuPresented ? 0.92 : 1.0)
    .onHover { isHovered = $0 }
    .simultaneousGesture(
      TapGesture().onEnded {
        isMenuPresented = true
      }
    )
    .onChange(of: trackID) { _, _ in
      isMenuPresented = false
    }
    .onDisappear {
      isMenuPresented = false
    }
    .animation(
      reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.72),
      value: isMenuPresented
    )
    .animation(
      TimbreMotion.microInteraction(reduceMotion: reduceMotion),
      value: isHovered
    )
    .help(L10n.tr("Song options"))
    .accessibilityLabel(L10n.tr("Song options"))
  }

  private var backgroundColor: Color {
    if isMenuPresented {
      return Color.primary.opacity(0.18)
    }
    if isHovered {
      return Color.primary.opacity(0.09)
    }
    return .clear
  }
}

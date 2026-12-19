import SwiftUI
import AppKit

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

    @State private var isWindowHovered = false
    @State private var isCloseHovered = false
    @State private var isArtworkHovered = false
    @State private var isTrackHovered = false
    @State private var isArtworkExpanded = false
    @State private var isArtworkResizing = false
    @State private var artworkExpandTask: Task<Void, Never>? = nil
    @State private var isVolumePopoverExpanded = false
    @State private var isVolumeHovered = false
    @State private var volumeDismissTask: Task<Void, Never>? = nil
    @State private var expandedPanel: SidePanel? = nil
    @State private var lastSidePanel: SidePanel = .queue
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
    private static let collapsedHeight: CGFloat = 152
    private static let expandedArtworkHeight: CGFloat = 468
    private static let expandedHeight: CGFloat = 536
    private static let minExpandedHeight: CGFloat = 320
    private static let maxExpandedHeight: CGFloat = 860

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
        !isArtworkExpanded && (expandedPanel != nil || effectiveDrawerHeight > 0.5 || drawerHeight > 0.5)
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

    private func subtitleText(for track: Track?) -> String {
        guard let track else {
            return L10n.tr("Pick a song from your library")
        }
        let artist = L10n.displayArtist(track.artist)
        let mirror = Mirror(reflecting: track)
        if let album = mirror.children.first(where: { $0.label == "album" || $0.label == "albumTitle" })?.value as? String,
           !album.isEmpty {
            return "\(artist) — \(album)"
        }
        return artist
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
        .accessibilityLabel(isFavourite ? L10n.tr("Remove from Favourites") : L10n.tr("Add to Favourites"))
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

        let currentTopY = windowAnchorController.currentWindowTopY()
            ?? NSApp.keyWindow?.frame.maxY
            ?? NSApp.mainWindow?.frame.maxY
        if anchorTopY == nil {
            anchorTopY = currentTopY
        }
        windowAnchorController.beginTransition(lockedTopY: anchorTopY)

        artworkExpandTask?.cancel()
        isArtworkResizing = true
        isArtworkHovered = false

        let nextExpanded = !isArtworkExpanded
        if reduceMotion {
            isArtworkExpanded = nextExpanded
            expandedPanel = nil
            drawerHeight = 0
            windowHeight = nil
            isArtworkResizing = false
            anchorTopY = nil
            windowAnchorController.endTransition()
            clearFreezeSnapshot()
        } else {
            withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                isArtworkExpanded = nextExpanded
                expandedPanel = nil
                drawerHeight = 0
                windowHeight = nil
            }
            artworkExpandTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(340))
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
                withAnimation(TimbreMotion.viewSwitch(reduceMotion: reduceMotion)) {
                    expandedPanel = nextPanel
                }
                unfreezeTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(240))
                    guard !Task.isCancelled else { return }
                    clearFreezeSnapshot()
                }
            }
            return
        }

        let currentTopY = windowAnchorController.currentWindowTopY()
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
                windowAnchorController.endTransition()
                clearFreezeSnapshot()
            } else {
                withAnimation(.easeInOut(duration: 0.24)) {
                    drawerHeight = 0
                }
                unfreezeTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(260))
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
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) {
                expandedPanel = nextPanel
                drawerHeight = 0
                windowHeight = Self.expandedHeight
            }

            if reduceMotion {
                drawerHeight = drawerExpandedHeight
                isPanelResizing = false
                anchorTopY = nil
                windowAnchorController.endTransition()
                clearFreezeSnapshot()
            } else {
                withAnimation(.easeOut(duration: 0.26)) {
                    drawerHeight = drawerExpandedHeight
                }
                unfreezeTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(300))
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
                .zIndex(10)

            if isDrawerVisible {
                VStack(spacing: 0) {
                    if expandedPanel != nil {
                        drawerSwitcher
                            .padding(.bottom, 2)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .opacity(Double(min(max(drawerFraction * 1.35, 0), 1)))
                            .offset(y: (1 - drawerFraction) * -14)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .frame(height: max(effectiveDrawerHeight, 0), alignment: .top)
                .clipped()
                .zIndex(0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .frame(
            minWidth: Self.minResizableWidth,
            idealWidth: Self.defaultWidth,
            maxWidth: Self.maxResizableWidth,
            minHeight: (isPanelResizing || isArtworkResizing) ? currentHeight : ((!isArtworkExpanded && expandedPanel != nil) ? Self.minExpandedHeight : baseHeaderHeight),
            idealHeight: currentHeight,
            maxHeight: (isPanelResizing || isArtworkResizing) ? currentHeight : ((!isArtworkExpanded && expandedPanel != nil) ? Self.maxExpandedHeight : baseHeaderHeight),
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
            topTrailingHoverControls
                .zIndex(20)
        }
        .onHover { isWindowHovered = $0 }
        .onDisappear {
            unfreezeTask?.cancel()
            artworkExpandTask?.cancel()
            volumeDismissTask?.cancel()
            windowAnchorController.endTransition()
        }
        .background {
            playerBarLikeBackground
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

        if isArtworkExpanded {
            VStack(spacing: 12) {
                if expandedPanel != nil {
                    HStack(spacing: 10) {
                        Button {
                            withAnimation(TimbreMotion.viewSwitch(reduceMotion: reduceMotion)) {
                                expandedPanel = nil
                            }
                        } label: {
                            ArtworkView(
                                artworkKey: track?.artworkKey,
                                size: 42,
                                cornerRadius: 8
                            )
                            .frame(width: 42, height: 42)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .shadow(color: .black.opacity(0.16), radius: 4, y: 2)
                        }
                        .buttonStyle(.plain)
                        .help(L10n.tr("Show Artwork"))
                        .accessibilityLabel(L10n.tr("Show Artwork"))

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 4) {
                                Text(track?.title ?? L10n.tr("Not Playing"))
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)

                                if let track {
                                    let isFav = library.isFavourite(track.id)
                                    if isFav || isTrackHovered {
                                        favouriteButton(for: track, isFavourite: isFav)
                                    }
                                }
                            }
                            .frame(height: 18, alignment: .leading)

                            Text(subtitleText(for: track))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .onHover { isTrackHovered = $0 }
                    }
                    .padding(.horizontal, 16)

                    drawerSwitcher
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                } else {
                    GeometryReader { geo in
                        let side = max(min(geo.size.width, geo.size.height), 120)
                        Button {
                            toggleArtworkExpanded()
                        } label: {
                            ZStack(alignment: .bottomTrailing) {
                                ArtworkView(
                                    artworkKey: track?.artworkKey,
                                    size: side,
                                    cornerRadius: 16
                                )
                                .frame(width: side, height: side)
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .shadow(color: .black.opacity(0.24), radius: 12, y: 6)

                                Image(systemName: "arrow.down.right.and.arrow.up.left")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 24, height: 24)
                                    .background(Circle().fill(.black.opacity(0.45)))
                                    .padding(10)
                                    .opacity(isArtworkHovered ? 1 : 0.72)
                            }
                        }
                        .buttonStyle(.plain)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                        .onHover { hovering in
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.14)) {
                                isArtworkHovered = hovering
                            }
                        }
                        .help(L10n.tr("Collapse Artwork"))
                        .accessibilityLabel(L10n.tr("Collapse Artwork"))
                        .contextMenu {
                            if let track {
                                TrackMenuItems(ids: [track.id], favouriteID: track.id)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal, 16)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(track?.title ?? L10n.tr("Not Playing"))
                                .font(.headline.weight(.semibold))
                                .lineLimit(1)

                            if let track {
                                let isFav = library.isFavourite(track.id)
                                if isFav || isTrackHovered {
                                    favouriteButton(for: track, isFavourite: isFav)
                                }
                            }
                        }
                        .frame(height: 20, alignment: .leading)

                        Text(subtitleText(for: track))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onHover { isTrackHovered = $0 }
                    .padding(.horizontal, 16)
                }

                progressRow(track: track)
                    .padding(.horizontal, 16)
                transportRow(track: track, hasQueue: queue != nil, isShuffleOn: isShuffleOn, repeatMode: repeatMode, isRepeatOn: isRepeatOn)
                    .padding(.horizontal, 16)
            }
            .padding(.top, 34)
            .padding(.bottom, 14)
            .background {
                MiniPlayerHeaderDragHandle()
            }
        } else {
            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    Button {
                        toggleArtworkExpanded()
                    } label: {
                        let baseSize: CGFloat = 52
                        let hoverSize: CGFloat = 56
                        let activeSize: CGFloat = (!reduceMotion && isArtworkHovered && track != nil) ? hoverSize : baseSize
                        let activeRadius: CGFloat = (isArtworkHovered && track != nil) ? 11 : 10

                        ZStack {
                            ArtworkView(
                                artworkKey: track?.artworkKey,
                                size: activeSize,
                                cornerRadius: activeRadius
                            )
                            .frame(width: activeSize, height: activeSize)

                            if isArtworkHovered && track != nil {
                                Color.black.opacity(0.34)

                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .shadow(color: .black.opacity(0.45), radius: 2, x: 0, y: 1)
                                    .scaleEffect(reduceMotion ? 1.0 : 1.05)
                                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
                            }
                        }
                        .frame(width: activeSize, height: activeSize)
                        .clipShape(RoundedRectangle(cornerRadius: activeRadius, style: .continuous))
                        .shadow(color: .black.opacity(0.16), radius: 6, y: 2)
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
                    .help(L10n.tr("Expand Artwork"))
                    .accessibilityLabel(L10n.tr("Expand Artwork"))
                    .contextMenu {
                        if let track {
                            TrackMenuItems(ids: [track.id], favouriteID: track.id)
                        }
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(track?.title ?? L10n.tr("Not Playing"))
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                                .contentTransition(.opacity)

                            if let track {
                                let isFav = library.isFavourite(track.id)
                                if isFav || isTrackHovered {
                                    favouriteButton(for: track, isFavourite: isFav)
                                }
                            }
                        }
                        .frame(height: 18, alignment: .leading)

                        Text(subtitleText(for: track))
                            .font(.caption)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .contentTransition(.opacity)
                    }
                    .animation(TimbreMotion.contentChange(reduceMotion: reduceMotion), value: track?.id)
                    .onHover { isTrackHovered = $0 }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                progressRow(track: track)
                transportRow(track: track, hasQueue: queue != nil, isShuffleOn: isShuffleOn, repeatMode: repeatMode, isRepeatOn: isRepeatOn)
            }
            .padding(.top, 22)
            .padding(.bottom, 12)
            .padding(.horizontal, 14)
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
            panelToggleButton(
                panel: .lyrics,
                systemImage: "quote.bubble",
                label: L10n.tr("Lyrics")
            )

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

            panelToggleButton(
                panel: .queue,
                systemImage: "list.bullet",
                label: L10n.tr("Queue")
            )
        }
    }

    private var drawerSwitcher: some View {
        let activePanel = expandedPanel ?? lastSidePanel
        let isLyrics = activePanel == .lyrics
        let isQueue = activePanel == .queue
        let closePanel = {
            if let current = expandedPanel {
                togglePanel(current)
            }
        }

        return ZStack {
            drawerContent(for: .lyrics, onDone: closePanel)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .opacity(isLyrics ? 1 : 0)
                .offset(x: reduceMotion ? 0 : (isLyrics ? 0 : -TimbreMotion.peerSlideOffset))
                .allowsHitTesting(isLyrics)
                .accessibilityHidden(!isLyrics)

            drawerContent(for: .queue, onDone: closePanel)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .opacity(isQueue ? 1 : 0)
                .offset(x: reduceMotion ? 0 : (isQueue ? 0 : TimbreMotion.peerSlideOffset))
                .allowsHitTesting(isQueue)
                .accessibilityHidden(!isQueue)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .animation(TimbreMotion.viewSwitch(reduceMotion: reduceMotion), value: activePanel)
    }

    @ViewBuilder
    private var playerBarLikeBackground: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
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
            foreground: isActive ? themeManager.accentColor : .primary,
            isSelected: isActive,
            width: 28,
            height: 26
        ) {
            togglePanel(panel)
        }
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    @ViewBuilder
    private func drawerContent(for panel: SidePanel, onDone: @escaping () -> Void) -> some View {
        let base = Group {
            switch panel {
            case .lyrics:
                LyricsView(showsOptionsMenu: false, onDone: onDone)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .queue:
                QueuesView(
                    embeddedInInspector: true,
                    showsToolbarActions: false,
                    onDone: onDone
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.top, -10)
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

    private var topTrailingHoverControls: some View {
        let isShown = isWindowHovered || isVolumePopoverExpanded
        return HStack(alignment: .center, spacing: 6) {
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
                .frame(height: 20)
                .transition(.opacity)
            }

            if !isVolumePopoverExpanded {
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.84)) {
                        isVolumePopoverExpanded.toggle()
                    }
                } label: {
                    Image(systemName: volumeIconName)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.primary.opacity(isVolumeHovered ? 0.95 : 0.72))
                        .frame(width: 20, height: 20)
                        .background(
                            Circle()
                                .fill(Color.primary.opacity(isVolumeHovered ? 0.22 : 0.12))
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .frame(width: 20, height: 20)
                .onHover { isVolumeHovered = $0 }
                .accessibilityLabel(L10n.tr("Volume"))
                .help(L10n.tr("Volume"))
                .transition(.opacity)
            }

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.primary.opacity(isCloseHovered ? 0.95 : 0.72))
                    .frame(width: 20, height: 20)
                    .background(
                        Circle()
                            .fill(Color.primary.opacity(isCloseHovered ? 0.22 : 0.12))
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .frame(width: 20, height: 20)
            .onHover { isCloseHovered = $0 }
            .accessibilityLabel(L10n.tr("Close"))
            .help(L10n.tr("Close"))
        }
        .frame(height: 20, alignment: .center)
        .padding(.top, 10)
        .padding(.trailing, 10)
        .opacity(isShown ? 1 : 0)
        .allowsHitTesting(isShown)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: isShown)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: isVolumeHovered)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: isCloseHovered)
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
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.88))
                    .frame(width: 18, height: 18)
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
            .frame(width: 58, height: 18)
        }
        .padding(.leading, 4)
        .padding(.trailing, 8)
        .frame(height: 22)
        .background {
            let fill: Color = colorScheme == .dark
                ? Color.white.opacity(0.14)
                : Color.black.opacity(0.08)
            ZStack {
                shape.fill(.ultraThinMaterial).opacity(0.65)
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

    func currentWindowTopY() -> CGFloat? {
        window?.frame.maxY
    }

    func beginTransition(lockedTopY: CGFloat?) {
        self.lockedTopY = lockedTopY ?? window?.frame.maxY
        self.isTransitioning = true
    }

    func endTransition() {
        self.isTransitioning = false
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
        let targetMinHeight = isTransitioning ? collapsedHeight : (isExpanded ? minExpandedHeight : collapsedHeight)
        let targetMaxHeight = isTransitioning ? maxExpandedHeight : (isExpanded ? maxExpandedHeight : collapsedHeight)
        if abs(window.minSize.height - targetMinHeight) > 0.5 || abs(window.minSize.width - minWidth) > 0.5 {
            window.minSize = NSSize(width: minWidth, height: targetMinHeight)
        }
        if abs(window.maxSize.height - targetMaxHeight) > 0.5 || abs(window.maxSize.width - maxWidth) > 0.5 {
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

        init(controller: MiniPlayerAnchorController, onWindowHeightChange: @escaping (CGFloat, Bool) -> Void) {
            self.controller = controller
            self.onWindowHeightChange = onWindowHeightChange
        }

        func attach(to window: NSWindow) {
            controller.window = window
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
                    let isUserDragging = NSEvent.pressedMouseButtons != 0
                    self.onWindowHeightChange(window.frame.height, isUserDragging)
                    if isUserDragging {
                        self.pinnedTopY = window.frame.maxY
                        return
                    }
                    let targetTop = self.controller.lockedTopY ?? self.pinnedTopY
                    if let targetTop {
                        var frame = window.frame
                        if abs(frame.maxY - targetTop) > 1.5 {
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

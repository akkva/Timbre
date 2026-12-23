import SwiftUI

struct MiniPlayerView: View {
  static let height: CGFloat = 60
  static let extendedTransportMinWidth: CGFloat = 520

  static func showsExtendedTransport(forWidth width: CGFloat) -> Bool {
    width >= extendedTransportMinWidth
  }

  var isGlassAccessory: Bool = false
  var isLyricsActive: Bool = false
  var onLyrics: (() -> Void)? = nil
  var isQueueActive: Bool = false
  var onQueue: (() -> Void)? = nil
  let onOpen: () -> Void

  @Environment(PlayerController.self) private var player
  @Environment(QueueStore.self) private var queues
  @Environment(\.themeManager) private var themeManager
  @Environment(\.openWindow) private var openWindow
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var barWidth: CGFloat = 0
  @State private var isTrackHovered = false
  @State private var isMoreHovered = false

  var body: some View {
    if let track = player.currentTrack {
      Group {
        if isGlassAccessory {
          macRow(track: track)
        } else {
          VStack(spacing: 0) {
            ProgressView(
              value: min(player.currentTime, max(player.duration, 0.01)),
              total: max(player.duration, 0.01)
            )
            .progressViewStyle(.linear)
            .scaleEffect(x: 1, y: 0.5, anchor: .top)
            macRow(track: track)
          }
          .background {
            if !themeManager.isWindowTranslucent && themeManager.activeBackgroundColor == nil {
              Rectangle().fill(.bar)
            }
          }
        }
      }
    }
  }

  private func macRow(track: Track) -> some View {
    let queue = queues.active
    let isShuffleOn = queue?.shuffle ?? false
    let repeatMode = queue?.repeatMode ?? .off
    let extended = Self.showsExtendedTransport(forWidth: barWidth)
    return HStack(spacing: 8) {
      Button(action: onOpen) {
        HStack(spacing: 10) {
          ArtworkView(
            artworkKey: track.artworkKey,
            size: isGlassAccessory ? 34 : 40
          )
          .id(track.id)
          .transition(.opacity)
          .animation(TimbreMotion.contentChange(reduceMotion: reduceMotion), value: track.id)

          VStack(alignment: .leading, spacing: 1) {
            Text(track.title)
              .font(.subheadline.weight(.medium))
              .lineLimit(1)
              .contentTransition(.opacity)
            Text(L10n.displayArtist(track.artist))
              .font(.footnote)
              .foregroundStyle(.secondary)
              .lineLimit(1)
              .contentTransition(.opacity)
          }
          .animation(TimbreMotion.contentChange(reduceMotion: reduceMotion), value: track.id)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .background(
          isTrackHovered ? Color.primary.opacity(0.06) : .clear,
          in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .frame(minWidth: 96, maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .onHover { isTrackHovered = $0 }
      .animation(TimbreMotion.microInteraction(reduceMotion: reduceMotion), value: isTrackHovered)
      .accessibilityLabel(L10n.tr("Open Now Playing"))
      .contextMenu {
        TrackMenuItems(ids: [track.id], favouriteID: track.id)
      }

      HStack(spacing: 2) {
        if extended {
          DockIconButton(
            title: L10n.tr("Shuffle"),
            systemImage: "shuffle",
            font: .footnote,
            foreground: isShuffleOn ? themeManager.accentColor : .secondary,
            width: 26,
            height: 28
          ) {
            withAnimation(TimbreMotion.symbolToggle(reduceMotion: reduceMotion)) {
              player.toggleShuffle()
            }
          }
          .disabled(queue == nil)
        }

        DockIconButton(
          title: L10n.tr("Previous"),
          systemImage: "backward.fill",
          font: .subheadline,
          foreground: .primary,
          width: 28,
          height: 28
        ) {
          player.previous()
        }
        .disabled(queue == nil)

        DockIconButton(
          title: L10n.tr("Play or Pause"),
          systemImage: player.isPlaying ? "pause.fill" : "play.fill",
          font: .body,
          foreground: .primary,
          width: 32,
          height: 28
        ) {
          player.togglePlayPause()
        }
        .contentTransition(.symbolEffect(.replace))
        .animation(TimbreMotion.symbolToggle(reduceMotion: reduceMotion), value: player.isPlaying)

        DockIconButton(
          title: L10n.tr("Next"),
          systemImage: "forward.fill",
          font: .subheadline,
          foreground: .primary,
          width: 28,
          height: 28
        ) {
          player.next()
        }
        .disabled(queue == nil)

        if extended {
          DockIconButton(
            title: L10n.tr("Repeat"),
            systemImage: repeatMode == .one ? "repeat.1" : "repeat",
            font: .footnote,
            foreground: repeatMode == .off ? .secondary : themeManager.accentColor,
            width: 26,
            height: 28
          ) {
            withAnimation(TimbreMotion.symbolToggle(reduceMotion: reduceMotion)) {
              player.cycleRepeat()
            }
          }
          .disabled(queue == nil)
          .contentTransition(.symbolEffect(.replace))
        }
      }
      .fixedSize(horizontal: true, vertical: false)

      Rectangle()
        .fill(Color.primary.opacity(0.14))
        .frame(width: 1, height: 18)
        .padding(.horizontal, 2)
        .accessibilityHidden(true)

      let showSecondaryActions = barWidth <= 0 || barWidth >= 430
      HStack(spacing: 2) {
        if showSecondaryActions {
          Menu {
            TrackMenuItems(ids: [track.id], favouriteID: track.id)
          } label: {
            Image(systemName: "ellipsis.circle")
              .font(.body)
              .foregroundStyle(.secondary)
              .frame(width: 28, height: 28)
              .background(
                isMoreHovered ? Color.primary.opacity(0.08) : .clear,
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
              )
              .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
          }
          .buttonStyle(.borderless)
          .onHover { isMoreHovered = $0 }
          .animation(
            TimbreMotion.microInteraction(reduceMotion: reduceMotion), value: isMoreHovered
          )
          .help(L10n.tr("Song options"))
          .accessibilityLabel(L10n.tr("Song options"))
        }

        DockIconButton(
          title: L10n.tr("Lyrics"),
          systemImage: "quote.bubble",
          font: .subheadline,
          foreground: isLyricsActive ? themeManager.accentColor : .primary,
          isSelected: isLyricsActive,
          width: 28,
          height: 28
        ) {
          onLyrics?()
        }

        DockIconButton(
          title: L10n.tr("Queue"),
          systemImage: "list.bullet",
          font: .subheadline,
          foreground: isQueueActive ? themeManager.accentColor : .primary,
          isSelected: isQueueActive,
          width: 28,
          height: 28
        ) {
          onQueue?()
        }

        if showSecondaryActions {
          DockIconButton(
            title: L10n.tr("Mini Player"),
            systemImage: "pip.enter",
            font: .subheadline,
            foreground: .secondary,
            width: 28,
            height: 28
          ) {
            openWindow(id: "mini-player")
          }
        }
      }
      .fixedSize(horizontal: true, vertical: false)
    }
    .padding(.horizontal, isGlassAccessory ? 12 : 14)
    .padding(.vertical, isGlassAccessory ? 4 : 6)
    .onGeometryChange(for: CGFloat.self) {
      $0.size.width
    } action: {
      barWidth = $0
    }
  }
}

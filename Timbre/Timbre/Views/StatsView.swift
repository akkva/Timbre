import AppKit
import SwiftUI

struct StatsView: View {
  private static let rowInsets = EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16)
  private static let fullBleedRowInsets = EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0)

  enum Section: String, CaseIterable, Identifiable {
    case recent = "Recent"
    case counts = "Plays"
    case stale = "Not Lately"
    case never = "Never"
    var id: String { rawValue }

    @MainActor
    var localizedTitle: String { L10n.tr(rawValue) }

    @MainActor
    var emptyTitle: String {
      switch self {
      case .recent: L10n.tr("Nothing Played Yet")
      case .counts: L10n.tr("No Plays Yet")
      case .stale: L10n.tr("Nothing Neglected")
      case .never: L10n.tr("Everything Played")
      }
    }

    @MainActor
    var emptyText: String {
      switch self {
      case .recent: L10n.tr("Songs appear here a few seconds after they start playing.")
      case .counts: L10n.tr("A song counts as played once you have listened to half of it.")
      case .stale:
        L10n.tr(
          "Songs you have not listened to for %@ days appear here.",
          String(PlayHistoryStore.staleAfterDays))
      case .never: L10n.tr("Every song in your library has been played at least once.")
      }
    }
  }

  enum CountOrder: String, CaseIterable, Identifiable {
    case most = "Most Played First"
    case least = "Least Played First"
    var id: String { rawValue }

    @MainActor
    var localizedTitle: String { L10n.tr(rawValue) }
  }

  @Environment(PlayHistoryStore.self) private var history
  @Environment(LibraryStore.self) private var library
  @Environment(PlayerController.self) private var player
  @Environment(\.appNavigation) private var navigation
  @Environment(\.themeManager) private var themeManager
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @AppStorage("statsSection") private var section: Section = .recent
  @AppStorage("statsCountOrder") private var order: CountOrder = .most

  private struct StatsSnapshot: Equatable {
    let key: String
    let tracks: [Track]
    let playedCount: Int
    let fraction: Double
    let neverPlayedCount: Int
    let topArtists: [PlayHistoryStore.ArtistStat]
    let topAlbums: [PlayHistoryStore.AlbumStat]
  }

  @State private var cachedSnapshot: StatsSnapshot?
  @State private var cursorSyncToken = 0

  private func buildSnapshot(eligible: [Track]) -> StatsSnapshot {
    let key = "\(history.revision)|\(eligible.count)|\(section.rawValue)|\(order.rawValue)"
    let computedTracks = computeTracks(from: eligible)
    let playedCount = eligible.filter { history.count(for: $0.id) > 0 }.count
    let fraction = history.playedLibraryFraction(from: eligible)
    let neverCount = history.neverPlayed(eligible).count
    let topArtists = history.topArtists(from: eligible, limit: 5)
    let topAlbums = history.topAlbums(from: eligible, limit: 5)
    return StatsSnapshot(
      key: key,
      tracks: computedTracks,
      playedCount: playedCount,
      fraction: fraction,
      neverPlayedCount: neverCount,
      topArtists: topArtists,
      topAlbums: topAlbums
    )
  }

  private func computeTracks(from eligible: [Track]) -> [Track] {
    switch section {
    case .recent: history.recentlyPlayed(eligible)
    case .counts:
      order == .most ? history.mostPlayed(eligible) : history.leastPlayed(eligible)
    case .stale: history.notPlayedLately(eligible)
    case .never: history.neverPlayed(eligible)
    }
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
    let eligible = library.tracks
    let snapshot = buildSnapshot(eligible: eligible)
    let tracks = snapshot.tracks
    let trackIDs = tracks.map(\.id)
    let listView = List {
      totals(neverCount: snapshot.neverPlayedCount).listRowSeparator(.hidden)

      if history.totalPlays > 0 {
        insightsCard(eligible: eligible, snapshot: snapshot)
          .listRowSeparator(.hidden)
      }

      if section == .counts {
        Picker(selection: $order) {
          ForEach(CountOrder.allCases) { item in
            Text(item.localizedTitle).tag(item)
          }
        } label: {
          Label(order.localizedTitle, systemImage: "arrow.up.arrow.down").font(.subheadline)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .listRowSeparator(.hidden)
      }

      if tracks.isEmpty {
        ContentUnavailableView(
          section.emptyTitle, systemImage: "chart.bar", description: Text(section.emptyText)
        )
        .frame(maxWidth: .infinity)
        .padding(.top, 28)
        .padding(.bottom, 24)
        .listRowSeparator(.hidden)
      } else {
        ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
          let isFavourite = library.isFavourite(track.id)
          let isCurrentTrack = player.currentTrack?.id == track.id
          let matchedAlbum = resolvedAlbum(for: track)

          StatsTrackRowView(
            track: track,
            subtitle: L10n.displayArtist(track.artist),
            subtitlePrefix: captionPrefix(track),
            rowInsets: Self.rowInsets,
            isFavourite: isFavourite,
            isAvailable: library.isAvailable(track),
            cursorSyncToken: cursorSyncToken,
            accentColor: themeManager.accentColor,
            showDivider: index < tracks.count - 1,
            onToggleFavourite: {
              library.toggleFavourite(track.id)
            },
            onArtistTap: {
              navigation.navigateToArtist(track.artist)
            },
            onAlbumTap: matchedAlbum.map { album in
              { navigation.navigateToAlbum(album) }
            },
            onArtworkTap: {
              if isCurrentTrack {
                player.togglePlayPause()
              } else {
                player.playInNamedQueue(trackIDs, name: "Stats", startAt: index)
              }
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
    .overlay(alignment: .bottom) {
      StatsBottomFadeMask(height: 96)
        .allowsHitTesting(false)
    }
    .navigationTitle(L10n.tr("Stats"))
    .modifier(StatsInlineNavTitleModifier())
    .animation(TimbreMotion.viewSwitch(reduceMotion: reduceMotion), value: section)
    .animation(TimbreMotion.viewSwitch(reduceMotion: reduceMotion), value: order)
    .toolbar {
      ToolbarItem(placement: .principal) {
        ContentSizedSegmentedControl(
          items: Section.allCases,
          selection: $section,
          title: { $0.localizedTitle }
        ) { newValue in
          withAnimation(TimbreMotion.viewSwitch(reduceMotion: reduceMotion)) {
            section = newValue
          }
        }
      }
    }
    return listView
  }

  private func insightsCard(eligible: [Track], snapshot: StatsSnapshot) -> some View {
    let playedCount = snapshot.playedCount
    let fraction = snapshot.fraction
    let topArtists = snapshot.topArtists
    let topAlbums = snapshot.topAlbums
    let maxArtistPlays = max(topArtists.first?.playCount ?? 1, 1)
    let maxAlbumPlays = max(topAlbums.first?.playCount ?? 1, 1)

    return VStack(alignment: .leading, spacing: 16) {
      Text(L10n.tr("Insights"))
        .font(.headline)

      VStack(alignment: .leading, spacing: 6) {
        HStack {
          Text(L10n.tr("Library Explored"))
            .font(.subheadline.weight(.medium))
            .lineLimit(1)
          Spacer(minLength: 8)
          Text("\(Int((fraction * 100).rounded()))% · \(playedCount) / \(eligible.count)")
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
        }
        GeometryReader { proxy in
          ZStack(alignment: .leading) {
            Capsule()
              .fill(Color.primary.opacity(0.10))
            Capsule()
              .fill(themeManager.accentColor)
              .frame(width: proxy.size.width * min(max(fraction, 0), 1))
          }
        }
        .frame(height: 7)
      }

      if !topArtists.isEmpty {
        VStack(alignment: .leading, spacing: 10) {
          Text(L10n.tr("Top Artists"))
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)

          ForEach(topArtists, id: \.artist) { stat in
            let ratio = Double(stat.playCount) / Double(maxArtistPlays)
            NavigationLink(value: stat.artist) {
              insightBarRow(
                title: L10n.displayArtist(stat.artist),
                subtitle: nil,
                playCount: stat.playCount,
                ratio: ratio
              ) {
                ArtistAvatarView(artist: stat.artist, artworkKey: stat.artworkKey, size: 32)
              }
            }
            .buttonStyle(.plain)
          }
        }
      }

      if !topAlbums.isEmpty {
        VStack(alignment: .leading, spacing: 10) {
          Text(L10n.tr("Top Albums"))
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)

          ForEach(topAlbums) { stat in
            let ratio = Double(stat.playCount) / Double(maxAlbumPlays)
            let matchedAlbum = library.albums.first {
              $0.title == stat.album && $0.artist == stat.artist
            }
            let row = insightBarRow(
              title: L10n.displayAlbum(stat.album),
              subtitle: L10n.displayArtist(stat.artist),
              playCount: stat.playCount,
              ratio: ratio
            ) {
              ArtworkView(artworkKey: stat.artworkKey, size: 32, cornerRadius: 6)
            }
            if let matchedAlbum {
              NavigationLink(value: matchedAlbum) {
                row
              }
              .buttonStyle(.plain)
            } else {
              row
            }
          }
        }
      }
    }
    .padding(14)
    .background(
      AppCardBackground(
        themeManager: themeManager,
        colorScheme: colorScheme
      )
    )
    .padding(.vertical, 4)
  }

  private func insightBarRow<Thumb: View>(
    title: String,
    subtitle: String?,
    playCount: Int,
    ratio: Double,
    @ViewBuilder thumbnail: () -> Thumb
  ) -> some View {
    HStack(spacing: 10) {
      thumbnail()
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 8) {
          Text(title)
            .font(.subheadline.weight(.medium))
            .lineLimit(1)
            .layoutPriority(0.5)
          if let subtitle, !subtitle.isEmpty {
            Text(subtitle)
              .font(.caption)
              .foregroundStyle(.secondary)
              .lineLimit(1)
          }
          Spacer(minLength: 4)
          Text(L10n.playCount(playCount))
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .layoutPriority(1)
        }
        GeometryReader { proxy in
          ZStack(alignment: .leading) {
            Capsule()
              .fill(Color.primary.opacity(0.08))
            Capsule()
              .fill(themeManager.accentColor.opacity(0.85))
              .frame(width: max(6, proxy.size.width * min(max(ratio, 0), 1)))
          }
        }
        .frame(height: 5)
      }
    }
  }

  private func totals(neverCount: Int) -> some View {
    HStack {
      total("\(history.totalPlays)", L10n.playUnit(history.totalPlays))
      Rectangle()
        .fill(Color.primary.opacity(0.14))
        .frame(width: 0.75, height: 18)
      StatsListeningTimeCell()
      Rectangle()
        .fill(Color.primary.opacity(0.14))
        .frame(width: 0.75, height: 18)
      total("\(neverCount)", L10n.tr("never played"))
    }
    .padding(.vertical, 6)
  }

  private func total(_ value: String, _ label: String) -> some View {
    VStack(spacing: 2) {
      Text(value).font(.title3.weight(.semibold).monospacedDigit()).lineLimit(1).minimumScaleFactor(
        0.6)
      Text(label)
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
    .frame(maxWidth: .infinity)
  }

  private func captionPrefix(_ track: Track) -> String? {
    switch section {
    case .recent, .stale:
      return history.lastPlayed(for: track.id).map { L10n.formatRelativeDate($0) }
    case .counts:
      return L10n.playCount(history.count(for: track.id))
    case .never:
      return nil
    }
  }
}

private struct StatsTrackRowView: View {
  let track: Track
  let subtitle: String
  var subtitlePrefix: String? = nil
  let rowInsets: EdgeInsets
  let isFavourite: Bool
  let isAvailable: Bool
  let cursorSyncToken: Int
  let accentColor: Color
  let showDivider: Bool
  let onToggleFavourite: () -> Void
  let onArtistTap: () -> Void
  let onAlbumTap: (() -> Void)?
  let onArtworkTap: () -> Void

  @State private var isHovered = false

  var body: some View {
    TrackRow(
      track: track,
      subtitle: subtitle,
      subtitlePrefix: subtitlePrefix,
      trailingAccessory: isFavourite || isHovered
        ? AnyView(favouriteButton)
        : nil,
      onArtistTap: onArtistTap,
      onAlbumTap: onAlbumTap,
      onArtworkTap: onArtworkTap,
      isRowHovered: isHovered,
      showsHoverPlayButton: isAvailable,
      cursorSyncToken: cursorSyncToken
    )
    .padding(rowInsets)
    .frame(maxWidth: .infinity, alignment: .leading)
    .contentShape(Rectangle())
    .background {
      if isHovered {
        Color.primary.opacity(0.045)
          .padding(.horizontal, -24)
      }
    }
    .overlay(alignment: .bottom) {
      if showDivider {
        AppDivider(leadingIndent: 72, opacity: 0.12)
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
      TrackMenuItems(ids: [track.id], favouriteID: track.id)
    }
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

private struct StatsInlineNavTitleModifier: ViewModifier {
  func body(content: Content) -> some View {
    content
  }
}

private struct StatsListeningTimeCell: View {
  @Environment(PlayHistoryStore.self) private var history

  var body: some View {
    VStack(spacing: 2) {
      Text(L10n.listeningDuration(history.totalSeconds))
        .font(.title3.weight(.semibold).monospacedDigit())
        .lineLimit(1)
        .minimumScaleFactor(0.6)
      Text(L10n.tr("listened"))
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
    .frame(maxWidth: .infinity)
  }
}

private struct StatsBottomFadeMask: View {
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

import AppKit
import SwiftUI

private enum SharedPlatformColors {
  static var promptFieldFill: Color {
    Color(nsColor: .textBackgroundColor).opacity(0.85)
  }
}

private struct NamePromptSheetPresentationModifier: ViewModifier {
  func body(content: Content) -> some View {
    content
      .frame(minWidth: 380, idealWidth: 420, maxWidth: 460)
  }
}

struct ArtworkView: View {
  let artworkKey: String?
  var size: CGFloat?
  var cornerRadius: CGFloat? = nil

  @Environment(LibraryStore.self) private var library
  @Environment(\.colorScheme) private var colorScheme
  @State private var image: NSImage?

  private var placeholderBackground: Color {
    guard image == nil else { return Color.clear }
    return colorScheme == .dark ? Color.white.opacity(0.14) : Color.primary.opacity(0.08)
  }

  private var placeholderIconColor: Color {
    colorScheme == .dark ? Color.white.opacity(0.65) : Color.secondary.opacity(0.75)
  }

  var body: some View {
    let resolvedImage = image
    placeholderBackground
      .aspectRatio(1, contentMode: .fit)
      .overlay {
        if let resolvedImage {
          Image(nsImage: resolvedImage)
            .resizable()
            .scaledToFill()
        } else {
          Image(systemName: "music.note")
            .font(.system(size: (size ?? 120) * 0.4))
            .foregroundStyle(placeholderIconColor)
        }
      }
      .frame(width: size, height: size)
      .clipShape(
        RoundedRectangle(cornerRadius: cornerRadius ?? ((size ?? 160) * 0.1), style: .continuous)
      )
      .task(id: artworkKey) {
        guard let artworkKey else {
          if image != nil { image = nil }
          return
        }
        let cached = library.artwork.image(forKey: artworkKey)
        if image !== cached {
          image = cached
        }
      }
  }
}

struct TrackRow: View {
  let track: Track
  var subtitle: String?
  var subtitlePrefix: String? = nil
  var subtitleAlbumLabel: String? = nil
  var isHighlighted: Bool? = nil
  var isPlayingTrack: Bool? = nil
  var isAvailable: Bool? = nil
  var useNeutralTint: Bool = false
  var neutralActiveColor: Color? = nil
  var showsArtwork: Bool = true
  var showsSubtitle: Bool = true
  var albumColumnText: String? = nil
  var albumColumnWidth: CGFloat = 260
  var genreColumnText: String? = nil
  var genreColumnWidth: CGFloat = 130
  var yearColumnText: String? = nil
  var yearColumnWidth: CGFloat = 64
  var playCountColumnText: String? = nil
  var playCountColumnWidth: CGFloat = 76
  var trailingAccessory: AnyView? = nil
  var showsBuiltInPlayingIndicator: Bool = true
  var onArtistTap: (() -> Void)? = nil
  var onAlbumTap: (() -> Void)? = nil
  var onArtworkTap: (() -> Void)? = nil
  var isRowHovered: Bool = false
  var showsHoverPlayButton: Bool = false
  var hidesDuration: Bool = false
  var inlineStatusInSubtitle: Bool = false
  var showsArtworkDragHandleOnHover: Bool = false
  var dragPayload: String? = nil
  var onDragStart: ((String) -> Void)? = nil
  var cursorSyncToken: Int = 0

  @Environment(LibraryStore.self) private var library
  @Environment(PlayerController.self) private var player
  @Environment(\.themeManager) private var themeManager
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var activeTint: Color {
    useNeutralTint ? (neutralActiveColor ?? Color.white) : themeManager.accentColor
  }

  var body: some View {
    let isCurrent = isHighlighted ?? (player.currentTrack?.id == track.id)
    let showPlayingAnimation = isCurrent && (isPlayingTrack ?? player.isPlaying)
    let available = isAvailable ?? library.isAvailable(track)
    let showTrailingIndicator =
      showsBuiltInPlayingIndicator && !inlineStatusInSubtitle && isCurrent

    HStack(spacing: 8) {
      if showsArtwork {
        artworkCell(
          track: track,
          isCurrent: isCurrent,
          showPlayingAnimation: showPlayingAnimation
        )
      }
      VStack(alignment: .leading, spacing: showsSubtitle ? 2 : 0) {
        Text(track.title)
          .foregroundStyle(isCurrent ? activeTint : .primary)
          .lineLimit(1)
          .truncationMode(.tail)
        if showsSubtitle {
          let artistLabel = subtitle ?? L10n.displayArtist(track.artist)
          HStack(spacing: 4) {
            if let subtitlePrefix, !subtitlePrefix.isEmpty {
              Text(subtitlePrefix)
                .font(.subheadline)
                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
              Text("·")
                .font(.subheadline)
                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
            }

            if let onArtistTap {
              HoverLinkButton(
                label: artistLabel,
                font: .subheadline,
                baseColor: Color(nsColor: .secondaryLabelColor),
                hoverColor: .primary,
                lineLimit: 1,
                syncToken: cursorSyncToken,
                action: onArtistTap
              )
            } else {
              Text(artistLabel)
                .font(.subheadline)
                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                .lineLimit(1)
            }

            if let subtitleAlbumLabel, !subtitleAlbumLabel.isEmpty {
              Text("—")
                .font(.subheadline)
                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                .fixedSize(horizontal: true, vertical: false)

              if let onAlbumTap {
                HoverLinkButton(
                  label: subtitleAlbumLabel,
                  font: .subheadline,
                  baseColor: Color(nsColor: .secondaryLabelColor),
                  hoverColor: .primary,
                  lineLimit: 1,
                  truncationMode: .tail,
                  syncToken: cursorSyncToken,
                  action: onAlbumTap
                )
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .clipped()
              } else {
                Text(subtitleAlbumLabel)
                  .font(.subheadline)
                  .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                  .lineLimit(1)
                  .truncationMode(.tail)
              }
            }

            if inlineStatusInSubtitle && isCurrent {
              let indicator = Image(systemName: showPlayingAnimation ? "waveform" : "pause.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(activeTint)
              indicator.symbolEffect(
                .variableColor.iterative, isActive: showPlayingAnimation && !reduceMotion)
            }
          }
        }
      }
      .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
      .layoutPriority(1)
      Spacer(minLength: 12)
      HStack(spacing: 16) {
        if let albumColumnText {
          if let onAlbumTap {
            HoverLinkButton(
              label: albumColumnText,
              font: .body,
              baseColor: isCurrent ? activeTint : .primary,
              hoverColor: activeTint,
              lineLimit: 1,
              truncationMode: .tail,
              fixedWidth: albumColumnWidth,
              alignment: .leading,
              syncToken: cursorSyncToken,
              action: onAlbumTap
            )
            .layoutPriority(1)
          } else {
            Text(albumColumnText)
              .foregroundStyle(isCurrent ? activeTint : .primary)
              .lineLimit(1)
              .truncationMode(.tail)
              .frame(width: albumColumnWidth, alignment: .leading)
              .layoutPriority(1)
          }
        }
        if let genreColumnText {
          Text(genreColumnText)
            .foregroundStyle(isCurrent ? activeTint : .primary)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(width: genreColumnWidth, alignment: .leading)
            .layoutPriority(1)
        }
        if let yearColumnText {
          Text(yearColumnText)
            .font(.body.monospacedDigit())
            .foregroundStyle(isCurrent ? activeTint : .primary)
            .lineLimit(1)
            .frame(width: yearColumnWidth, alignment: .leading)
            .layoutPriority(1)
        }
        if let playCountColumnText {
          Text(playCountColumnText)
            .font(.body.monospacedDigit())
            .foregroundStyle(isCurrent ? activeTint : .primary)
            .lineLimit(1)
            .frame(width: playCountColumnWidth, alignment: .trailing)
            .layoutPriority(1)
        }
        if !hidesDuration || trailingAccessory != nil || showTrailingIndicator {
          HStack(spacing: 6) {
            Spacer(minLength: 0)
            if showTrailingIndicator {
              let indicator = Image(systemName: showPlayingAnimation ? "waveform" : "pause.fill")
                .foregroundStyle(activeTint)
              indicator.symbolEffect(
                .variableColor.iterative, isActive: showPlayingAnimation && !reduceMotion)
            }
            if let trailingAccessory {
              trailingAccessory
            }
            if !hidesDuration {
              Text(formatTime(track.duration))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(isCurrent ? activeTint : .secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            }
          }
          .frame(width: albumColumnText != nil ? 96 : nil, alignment: .trailing)
        }
      }
    }
    .contentShape(Rectangle())
    .opacity(available ? 1 : 0.4)
  }

  private func artworkCell(
    track: Track,
    isCurrent: Bool,
    showPlayingAnimation: Bool
  ) -> some View {
    HoverArtworkPlayButton(
      artworkKey: track.artworkKey,
      isPlaying: showPlayingAnimation,
      showsHoverPlayButton: showsHoverPlayButton,
      onTap: onArtworkTap
    )
  }

  private struct HoverArtworkPlayButton: View {
    let artworkKey: String?
    let isPlaying: Bool
    let showsHoverPlayButton: Bool
    let onTap: (() -> Void)?

    @State private var isArtworkHovered = false

    var body: some View {
      let shape = RoundedRectangle(cornerRadius: 4.4, style: .continuous)
      let content = ArtworkView(artworkKey: artworkKey, size: 44)
        .frame(width: 44, height: 44)
        .overlay {
          if showsHoverPlayButton && isArtworkHovered {
            ZStack {
              Color.black.opacity(0.45)
              Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
            }
            .clipShape(shape)
          }
        }
        .contentShape(shape)

      Group {
        if let onTap, showsHoverPlayButton {
          Button(action: onTap) {
            content
          }
          .buttonStyle(.plain)
          .help(isPlaying ? L10n.tr("Pause") : L10n.tr("Play"))
          .accessibilityLabel(isPlaying ? L10n.tr("Pause") : L10n.tr("Play"))
        } else {
          content
        }
      }
      .frame(width: 44, height: 44)
      .onHover { hovering in
        guard showsHoverPlayButton else {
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
  }

  @MainActor struct HoverLinkButton: View {
    let label: String
    let font: Font
    let baseColor: Color
    let hoverColor: Color
    var lineLimit: Int = 1
    var truncationMode: Text.TruncationMode = .tail
    var fixedWidth: CGFloat? = nil
    var alignment: Alignment = .leading
    var syncToken: Int = 0
    let action: () -> Void

    @State private var isHovered = false

    private var textOnlyLabel: some View {
      Text(label)
        .font(font)
        .foregroundStyle(isHovered ? hoverColor : baseColor)
        .lineLimit(lineLimit)
        .truncationMode(truncationMode)
        .frame(maxWidth: fixedWidth == nil ? nil : .infinity, alignment: alignment)
        .fixedSize(horizontal: fixedWidth == nil, vertical: false)
    }

    private var linkButton: some View {
      Button(action: action) {
        textOnlyLabel
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .onHover { hovering in
        isHovered = hovering
      }
      .onDisappear {
        isHovered = false
      }
      .pointerStyle(.link)
    }

    var body: some View {
      if let fixedWidth {
        linkButton
          .frame(width: fixedWidth, alignment: alignment)
      } else {
        linkButton
      }
    }
  }
}

struct TrackRows: View {
  let tracks: [Track]
  var queue: [Track]?
  var queueName: String? = nil
  var subtitle: ((Track) -> String)?
  var onTap: ((Int, Track) -> Void)?
  var isSelecting: Bool = false
  var selectedIDs: Binding<Set<String>>? = nil

  @Environment(LibraryStore.self) private var library
  @Environment(PlayerController.self) private var player
  @Environment(\.themeManager) private var themeManager

  var body: some View {
    ForEach(tracks.indices, id: \.self) { index in
      let track = tracks[index]
      let isSelected = selectedIDs?.wrappedValue.contains(track.id) == true
      let available = library.isAvailable(track)
      Button {
        if isSelecting {
          guard let selectedIDs else { return }
          if selectedIDs.wrappedValue.contains(track.id) {
            selectedIDs.wrappedValue.remove(track.id)
          } else {
            selectedIDs.wrappedValue.insert(track.id)
          }
        } else if let onTap {
          onTap(index, track)
        } else if let queueName {
          player.playInNamedQueue((queue ?? tracks).map(\.id), name: queueName, startAt: index)
        } else {
          player.play((queue ?? tracks).map(\.id), startAt: index)
        }
      } label: {
        HStack(spacing: 8) {
          if isSelecting {
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
              .font(.title3)
              .foregroundStyle(isSelected ? themeManager.accentColor : Color.secondary)
          }
          TrackRow(
            track: track,
            subtitle: subtitle?(track),
            isAvailable: available
          )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(!isSelecting && !available)
      .contextMenu {
        if !isSelecting {
          TrackMenuItems(ids: [track.id], favouriteID: track.id)
        }
      }
    }
  }
}

struct ReorderableTrackRow: View {
  let track: Track
  let index: Int
  let scopeID: String
  var subtitle: String? = nil
  var trackNumber: Int? = nil
  var isActive: Bool = false
  var isPlayingTrack: Bool? = nil
  var isAvailable: Bool = true
  var useNeutralTint: Bool = false
  var neutralActiveColor: Color? = nil
  let onTap: () -> Void
  var onArtworkTap: (() -> Void)? = nil
  var onArtistTap: (() -> Void)? = nil
  var onAlbumTap: (() -> Void)? = nil
  let onMove: (Int, Int) -> Void
  var onHoverMove: ((Int) -> Void)? = nil
  var onDragStart: ((String) -> Void)? = nil
  var onRemove: (() -> Void)? = nil
  var removeHelp: String? = nil
  var isSelecting: Bool = false
  var isSelected: Bool = false
  var onToggleSelect: (() -> Void)? = nil
  var isFullPlayerInspector: Bool = false
  var isMiniPlayerInspector: Bool = false
  var isRowHovered: Bool = false
  var onDropTargetChanged: ((Bool) -> Void)? = nil
  var showsDragHandle: Bool = true

  @Environment(\.themeManager) private var themeManager
  @State private var isDropTargeted = false

  private var activeTint: Color {
    useNeutralTint ? (neutralActiveColor ?? Color.white) : themeManager.accentColor
  }

  private var dragPayload: String {
    "\(scopeID):\(index)"
  }

  var body: some View {
    let usesBorderlessInspectorStyle = isFullPlayerInspector || isMiniPlayerInspector
    HStack(spacing: 4) {
      let rowContent = HStack(spacing: 10) {
        if isSelecting {
          Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
            .font(.title3)
            .foregroundStyle(isSelected ? themeManager.accentColor : Color.secondary)
        }
        if let trackNumber {
          Text("\(trackNumber)")
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(isActive ? activeTint : .secondary)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .frame(minWidth: 26, alignment: .trailing)
            .layoutPriority(1)
        }
        TrackRow(
          track: track,
          subtitle: subtitle,
          isHighlighted: isActive,
          isPlayingTrack: isPlayingTrack,
          isAvailable: isAvailable,
          useNeutralTint: useNeutralTint,
          neutralActiveColor: neutralActiveColor,
          onArtistTap: isSelecting ? nil : onArtistTap,
          onAlbumTap: isSelecting ? nil : onAlbumTap,
          onArtworkTap: isSelecting ? nil : onArtworkTap,
          showsHoverPlayButton: !isSelecting && onArtworkTap != nil && isAvailable,
          hidesDuration: usesBorderlessInspectorStyle,
          inlineStatusInSubtitle: usesBorderlessInspectorStyle
        )
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .contentShape(Rectangle())

      if isSelecting {
        Button {
          onToggleSelect?()
        } label: {
          rowContent
        }
        .buttonStyle(.borderless)
      } else if onArtworkTap != nil {
        rowContent
      } else {
        Button(action: onTap) {
          rowContent
        }
        .buttonStyle(.borderless)
        .disabled(!isAvailable)
      }

      if let onRemove, !isSelecting {
        let helpLabel = removeHelp ?? L10n.tr("Remove")
        Button {
          onRemove()
        } label: {
          Image(systemName: "minus.circle")
            .font(.subheadline)
            .foregroundStyle(Color.secondary)
            .frame(width: 24, height: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(helpLabel)
        .accessibilityLabel(helpLabel)
      }

      if showsDragHandle && !isSelecting {
        let isVisible = !usesBorderlessInspectorStyle || isRowHovered
        Image(systemName: "line.3.horizontal")
          .font(.caption)
          .foregroundStyle(.tertiary)
          .frame(width: 14, height: 22)
          .contentShape(Rectangle())
          .opacity(isVisible ? 1 : 0)
          .allowsHitTesting(isVisible)
          .animation(.easeOut(duration: 0.14), value: isRowHovered)
          .draggable(dragPayload) {
            HStack(spacing: 8) {
              ArtworkView(artworkKey: track.artworkKey, size: 28, cornerRadius: 4)
              Text(track.title)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .onAppear {
              onDragStart?(track.id)
            }
          }
          .help(L10n.tr("Reorder"))
      }
    }
    .dropDestination(for: String.self) { items, _ in
      guard let first = items.first,
        let sourceIndex = Self.parseSourceIndex(first, scopeID: scopeID),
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
      onDropTargetChanged?(targeted)
      if targeted {
        onHoverMove?(index)
      }
    }
  }

  static func parseSourceIndex(_ payload: String, scopeID: String) -> Int? {
    let prefix = "\(scopeID):"
    guard payload.hasPrefix(prefix) else { return nil }
    return Int(payload.dropFirst(prefix.count))
  }
}

struct TrackSortMenu: View {
  let selection: TrackSortOrder
  let onSelect: (TrackSortOrder) -> Void

  var body: some View {
    Menu(L10n.tr("Sort"), systemImage: "arrow.up.arrow.down") {
      ForEach(TrackSortOrder.allCases) { order in
        Toggle(
          order.localizedTitle,
          isOn: Binding(
            get: { selection == order },
            set: { isOn in
              if isOn {
                onSelect(order)
              }
            }
          )
        )
      }
    }
  }
}

@MainActor @Observable
final class NewPlaylistPrompt {
  var create: ((String) -> Void)?
  var songCount: Int?
}

struct NewPlaylistAlert: ViewModifier {
  @Environment(\.themeManager) private var themeManager
  @State private var prompt = NewPlaylistPrompt()

  func body(content: Content) -> some View {
    content
      .environment(prompt)
      .sheet(
        isPresented: Binding(
          get: { prompt.create != nil },
          set: {
            if !$0 {
              prompt.create = nil
              prompt.songCount = nil
            }
          }
        )
      ) {
        NamePromptSheet(
          title: L10n.tr("New Playlist"),
          subtitle: L10n.tr("Give your playlist a name."),
          placeholder: L10n.tr("Playlist name"),
          confirmLabel: L10n.tr("Create"),
          systemImage: "music.note.list",
          badgeText: prompt.songCount.flatMap {
            $0 > 0 ? L10n.tr("Includes %@", L10n.songCount($0)) : nil
          }
        ) { trimmed in
          let create = prompt.create
          prompt.create = nil
          prompt.songCount = nil
          create?(trimmed)
        }
        .environment(\.locale, LanguageManager.shared.effectiveLocale)
        .applyTheme(themeManager)
      }
  }
}

struct NamePromptSheet: View {
  let title: String
  let subtitle: String
  let placeholder: String
  let confirmLabel: String
  let systemImage: String
  var badgeText: String? = nil
  var prefersDark: Bool = false
  let onConfirm: (String) -> Void

  @Environment(\.dismiss) private var dismiss
  @Environment(\.languageManager) private var languageManager
  @Environment(\.themeManager) private var themeManager
  @Environment(\.colorScheme) private var colorScheme
  @State private var text: String
  @FocusState private var isFocused: Bool

  init(
    title: String,
    subtitle: String,
    placeholder: String,
    confirmLabel: String,
    systemImage: String,
    badgeText: String? = nil,
    initialName: String = "",
    prefersDark: Bool = false,
    onConfirm: @escaping (String) -> Void
  ) {
    self.title = title
    self.subtitle = subtitle
    self.placeholder = placeholder
    self.confirmLabel = confirmLabel
    self.systemImage = systemImage
    self.badgeText = badgeText
    self.prefersDark = prefersDark
    self.onConfirm = onConfirm
    _text = State(initialValue: initialName)
  }

  private var trimmed: String {
    text.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var sheetBackground: Color {
    prefersDark ? Color(red: 0.13, green: 0.11, blue: 0.17) : Color.clear
  }

  private var fieldBackground: Color {
    prefersDark ? Color.white.opacity(0.08) : SharedPlatformColors.promptFieldFill
  }

  private var fieldBorder: Color {
    if isFocused {
      return prefersDark ? Color.white.opacity(0.45) : themeManager.accentColor
    }
    return prefersDark ? Color.white.opacity(0.14) : Color.primary.opacity(0.12)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      HStack(alignment: .center, spacing: 14) {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .fill(
            LinearGradient(
              colors: [
                themeManager.accentColor.opacity(0.22), themeManager.accentColor.opacity(0.08),
              ],
              startPoint: .topLeading,
              endPoint: .bottomTrailing
            )
          )
          .frame(width: 48, height: 48)
          .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
              .strokeBorder(themeManager.accentColor.opacity(0.20), lineWidth: 0.75)
          }
          .overlay {
            Image(systemName: systemImage)
              .font(.title3.weight(.semibold))
              .foregroundStyle(themeManager.accentColor)
          }

        VStack(alignment: .leading, spacing: 4) {
          Text(title)
            .font(.title3.weight(.semibold))
          Text(subtitle)
            .font(.subheadline)
            .foregroundStyle(.secondary)
          if let badgeText, !badgeText.isEmpty {
            Text(badgeText)
              .font(.caption.weight(.medium))
              .foregroundStyle(themeManager.accentColor)
              .lineLimit(1)
              .truncationMode(.tail)
              .padding(.horizontal, 8)
              .padding(.vertical, 3)
              .background(themeManager.accentColor.opacity(0.12), in: Capsule())
              .padding(.top, 2)
          }
        }
        Spacer(minLength: 0)
      }

      HStack(spacing: 8) {
        TextField(placeholder, text: $text)
          .textFieldStyle(.plain)
          .font(.body)
          .foregroundStyle(prefersDark ? Color.white : Color.primary)
          .focused($isFocused)
          .submitLabel(.done)
          .onSubmit { submit() }

        if !text.isEmpty {
          Button {
            text = ""
          } label: {
            Image(systemName: "xmark.circle.fill")
              .foregroundStyle(.secondary)
          }
          .buttonStyle(.borderless)
          .accessibilityLabel(L10n.tr("Clear Filter"))
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 10)
      .background(fieldBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .strokeBorder(fieldBorder, lineWidth: isFocused ? 1.5 : 0.75)
      }
      .task {
        try? await Task.sleep(for: .milliseconds(120))
        isFocused = true
      }

      HStack(spacing: 10) {
        Spacer()
        Button(role: .cancel) {
          dismiss()
        } label: {
          Text(L10n.tr("Cancel"))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
        }
        .buttonStyle(.bordered)
        .keyboardShortcut(.cancelAction)

        Button {
          submit()
        } label: {
          Text(confirmLabel)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
        }
        .buttonStyle(.borderedProminent)
        .keyboardShortcut(.defaultAction)
        .disabled(trimmed.isEmpty)
      }
    }
    .padding(20)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(sheetBackground)
    .foregroundStyle(prefersDark ? Color.white : Color.primary)
    .modifier(NamePromptSheetPresentationModifier())
    .environment(\.colorScheme, prefersDark ? .dark : colorScheme)
    .preferredColorScheme(prefersDark ? .dark : nil)
    .environment(\.locale, languageManager.effectiveLocale)
  }

  private func submit() {
    let value = trimmed
    guard !value.isEmpty else { return }
    onConfirm(value)
    dismiss()
  }
}

struct QueueRowContextMenuOptions: Equatable {
  var showsPlayNext: Bool = true
  var showsAddToOtherQueue: Bool = true
  var showsPlayInNewQueue: Bool = true
  var showsSongInfo: Bool = true
  var showsRevealInFinder: Bool = true
  var showsGoTo: Bool = true
  var showsAddToPlaylist: Bool = true
  var showsFavourite: Bool = true
  var showsDelete: Bool = true
  var showsRemoveFromQueue: Bool = true

  static let all = QueueRowContextMenuOptions()
  static let none = QueueRowContextMenuOptions(
    showsPlayNext: false,
    showsAddToOtherQueue: false,
    showsPlayInNewQueue: false,
    showsSongInfo: false,
    showsRevealInFinder: false,
    showsGoTo: false,
    showsAddToPlaylist: false,
    showsFavourite: false,
    showsDelete: false,
    showsRemoveFromQueue: false
  )

  static let compactMiniPlayer = QueueRowContextMenuOptions(
    showsPlayNext: true,
    showsAddToOtherQueue: true,
    showsPlayInNewQueue: true,
    showsSongInfo: false,
    showsRevealInFinder: true,
    showsGoTo: false,
    showsAddToPlaylist: false,
    showsFavourite: true,
    showsDelete: false,
    showsRemoveFromQueue: true
  )

  var hasAnyTrackMenuItem: Bool {
    showsPlayNext || showsAddToOtherQueue || showsPlayInNewQueue || showsSongInfo
      || showsRevealInFinder || showsGoTo || showsAddToPlaylist || showsFavourite || showsDelete
  }
}

struct TrackMenuItems: View {
  let ids: [String]
  var favouriteID: String?
  var hideArtistInGoTo: Bool = false
  var hideAlbumInGoTo: Bool = false
  var options: QueueRowContextMenuOptions = .all

  @Environment(LibraryStore.self) private var library
  @Environment(QueueStore.self) private var queues
  @Environment(PlayerController.self) private var player
  @Environment(PlayHistoryStore.self) private var history: PlayHistoryStore?
  @Environment(NewPlaylistPrompt.self) private var newPlaylist
  @Environment(SongInfoPrompt.self) private var songInfo
  @Environment(DeleteItemPrompt.self) private var deletePrompt: DeleteItemPrompt?
  @Environment(\.appNavigation) private var navigation
  @Environment(\.lyricsStore) private var lyricsStore
  @Environment(\.toastManager) private var toastManager

  var body: some View {
    let hasQueueActions =
      options.showsPlayNext
      || (options.showsAddToOtherQueue && queues.queues.count > 1)
      || options.showsPlayInNewQueue
    let singleTrack: Track? = {
      guard ids.count == 1, let trackID = ids.first else { return nil }
      return library.track(trackID)
    }()
    let hasDetailActions: Bool = {
      guard let track = singleTrack else { return false }
      let hasFinder = options.showsRevealInFinder && library.url(for: track) != nil
      let matchingAlbum = resolvedAlbum(for: track)
      let hasGoTo =
        options.showsGoTo
        && (!hideArtistInGoTo || (!hideAlbumInGoTo && matchingAlbum != nil))
      return options.showsSongInfo || hasFinder || hasGoTo
    }()
    let hasLibraryActions =
      options.showsAddToPlaylist || (options.showsFavourite && favouriteID != nil)

    if options.showsPlayNext {
      Button(L10n.tr("Play Next"), systemImage: "text.line.first.and.arrowtriangle.forward") {
        player.playNext(ids)
        toastManager.show(
          L10n.tr("Playing next"), systemImage: "text.line.first.and.arrowtriangle.forward")
      }
    }
    if options.showsAddToOtherQueue && queues.queues.count > 1 {
      Menu(L10n.tr("Add to Other Queues"), systemImage: "rectangle.stack.badge.plus") {
        ForEach(queues.queues.filter { $0.id != queues.viewedQueueID }) { queue in
          Button(L10n.displayQueueName(queue.name)) {
            player.addToQueue(ids, queue: queue.id)
            toastManager.show(L10n.tr("Added to queue"), systemImage: "text.append")
          }
        }
      }
    }
    if options.showsPlayInNewQueue {
      Button(L10n.tr("Play in New Queue"), systemImage: "plus.rectangle.on.rectangle") {
        player.playInNewQueue(ids)
      }
    }
    if let track = singleTrack {
      if options.showsSongInfo {
        Button(L10n.tr("Song Info"), systemImage: "info.circle") {
          songInfo.show(track.id, library: library, history: history, navigation: navigation)
        }
      }
      if options.showsRevealInFinder, let fileURL = library.url(for: track) {
        Button(L10n.tr("Show in Finder"), systemImage: "folder") {
          revealInFinder(fileURL: fileURL)
        }
      }
      let matchingAlbum = resolvedAlbum(for: track)
      let showArtistInGoTo = !hideArtistInGoTo
      let showAlbumInGoTo = !hideAlbumInGoTo && matchingAlbum != nil
      if options.showsGoTo && (showArtistInGoTo || showAlbumInGoTo) {
        let artistLabel = L10n.displayArtist(track.artist)
        let albumLabel =
          matchingAlbum.map { L10n.displayAlbum($0.title) } ?? L10n.displayAlbum(track.album)
        Menu(L10n.tr("Go to"), systemImage: "arrow.right.circle") {
          if showArtistInGoTo {
            Button(L10n.tr("Artist"), systemImage: "music.mic") {
              navigation.navigateToArtist(track.artist)
            }
            .help(artistLabel)
          }
          if showAlbumInGoTo, let album = matchingAlbum {
            Button(L10n.tr("Album"), systemImage: "square.stack") {
              navigation.navigateToAlbum(album)
            }
            .help(albumLabel)
          }
        }
      }
    }
    if (hasQueueActions || hasDetailActions) && hasLibraryActions {
      Divider()
    }
    if options.showsAddToPlaylist {
      Menu(L10n.tr("Add to Playlist"), systemImage: "music.note.list") {
        ForEach(library.playlists) { playlist in
          Button(playlist.name) {
            library.add(ids, toPlaylist: playlist.id)
            toastManager.show(L10n.tr("Added to playlist"), systemImage: "music.note.list")
          }
        }
        Button(L10n.tr("New Playlist"), systemImage: "plus") {
          newPlaylist.songCount = ids.count
          newPlaylist.create = { [library, ids, toastManager] name in
            library.add(ids, toPlaylist: library.createPlaylist(name: name))
            toastManager.show(L10n.tr("Added to playlist"), systemImage: "music.note.list")
          }
        }
      }
    }
    if options.showsFavourite, let favouriteID {
      let isFavourite = library.isFavourite(favouriteID)
      Button(
        isFavourite ? L10n.tr("Remove from Favourites") : L10n.tr("Add to Favourites"),
        systemImage: isFavourite ? "heart.slash" : "heart"
      ) {
        library.toggleFavourite(favouriteID)
      }
    }
    if options.showsDelete, let track = singleTrack {
      if hasQueueActions || hasDetailActions || hasLibraryActions {
        Divider()
      }
      Button(
        L10n.tr("Delete…"),
        systemImage: "trash",
        role: .destructive
      ) {
        deletePrompt?.confirmTrack(track, library: library, lyricsStore: lyricsStore)
      }
    }
  }

  private func revealInFinder(fileURL: URL) {
    NSWorkspace.shared.activateFileViewerSelecting([fileURL])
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
}

struct PlayShuffleButtons: View {
  static let desktopButtonWidth: CGFloat = 140

  let ids: [String]
  var queueName: String? = nil
  @Environment(PlayerController.self) private var player
  @Environment(QueueStore.self) private var queues

  var body: some View {
    HStack(spacing: 12) {
      playButton
        .buttonStyle(.borderedProminent)
      shuffleButton
        .buttonStyle(.bordered)
      Spacer(minLength: 0)
    }
    .disabled(ids.isEmpty)
    .listRowSeparator(.hidden)
  }

  private var playButton: some View {
    Button {
      if let queueName {
        player.playInNamedQueue(ids, name: queueName, startAt: 0, shuffle: false)
      } else {
        if queues.active?.shuffle == true { player.toggleShuffle() }
        player.play(ids, startAt: 0)
      }
    } label: {
      buttonLabel(title: L10n.tr("Play"), systemImage: "play.fill")
    }
  }

  private var shuffleButton: some View {
    Button {
      let startIndex = Int.random(in: 0..<max(ids.count, 1))
      if let queueName {
        player.playInNamedQueue(ids, name: queueName, startAt: startIndex, shuffle: true)
      } else {
        if queues.active?.shuffle != true { player.toggleShuffle() }
        player.play(ids, startAt: startIndex)
      }
    } label: {
      buttonLabel(title: L10n.tr("Shuffle"), systemImage: "shuffle")
    }
  }

  @ViewBuilder
  private func buttonLabel(title: String, systemImage: String) -> some View {
    HStack(spacing: 6) {
      Image(systemName: systemImage)
      Text(title)
    }
    .lineLimit(1)
    .minimumScaleFactor(0.85)
    .frame(minWidth: 0, maxWidth: Self.desktopButtonWidth)
  }
}

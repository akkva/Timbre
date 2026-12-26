import SwiftUI
import UniformTypeIdentifiers

private struct PlayerLyricsHighlightColorKey: EnvironmentKey {
  static let defaultValue: Color? = nil
}

private struct MiniPlayerLyricsHighlightColorKey: EnvironmentKey {
  static let defaultValue: Color? = nil
}

private struct FullPlayerLyricsFontOverrideKey: EnvironmentKey {
  static let defaultValue: Bool = false
}

extension EnvironmentValues {
  var playerLyricsHighlightColor: Color? {
    get { self[PlayerLyricsHighlightColorKey.self] }
    set { self[PlayerLyricsHighlightColorKey.self] = newValue }
  }

  var miniPlayerLyricsHighlightColor: Color? {
    get { self[MiniPlayerLyricsHighlightColorKey.self] }
    set { self[MiniPlayerLyricsHighlightColorKey.self] = newValue }
  }

  var isFullPlayerLyrics: Bool {
    get { self[FullPlayerLyricsFontOverrideKey.self] }
    set { self[FullPlayerLyricsFontOverrideKey.self] = newValue }
  }
}

private struct LyricsInlineNavTitleModifier: ViewModifier {
  func body(content: Content) -> some View {
    content
  }
}

struct LyricsView: View {
  var embedded = false
  var isOverlay = false
  var showsOptionsMenu = true
  var allowsHoverTranslationToggle: Bool? = nil
  var onDone: (() -> Void)?

  @Environment(PlayerController.self) private var player: PlayerController?
  @Environment(LibraryStore.self) private var library: LibraryStore?
  @Environment(\.lyricsStore) private var store
  @Environment(\.languageManager) private var languageManager
  @Environment(\.themeManager) private var themeManager
  @Environment(\.toastManager) private var toastManager
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.dismiss) private var dismiss
  @Environment(\.playerLyricsHighlightColor) private var fullPlayerHighlightColor
  @Environment(\.miniPlayerLyricsHighlightColor) private var miniPlayerHighlightColor
  @Environment(\.isFullPlayerLyrics) private var isFullPlayerLyrics

  @AppStorage("timbre.lyrics.showTranslation") private var showTranslation = true
  @State private var lyricsPreferences = LyricsPreferencesStore()
  @State private var lyrics: Lyrics?
  @State private var source: LyricsSource?
  @State private var showImporter = false
  @State private var showCloudSearch = false
  @State private var importError: String?
  @State private var revision = 0
  @State private var autoSearchedTrackIDs: Set<String> = []
  @State private var autoSearchTask: Task<Void, Never>?
  @State private var isTranslationButtonVisible = false
  @State private var translationAutoHideTask: Task<Void, Never>?
  @State private var translationReappearCooldownTask: Task<Void, Never>?
  @State private var isTranslationCooldownActive = false
  @State private var isPointerInsideLyrics = false

  private var loadKey: String { "\(player?.currentTrack?.id ?? "")#\(revision)" }

  private var effectiveHighlightColor: Color {
    if let miniPlayerHighlightColor {
      return miniPlayerHighlightColor
    }
    if embedded, let fullPlayerHighlightColor {
      return fullPlayerHighlightColor
    }
    return themeManager.accentColor
  }

  private var allowedImportContentTypes: [UTType] {
    var types: [UTType] = [.plainText, .text, .xml]
    if let lrc = UTType(filenameExtension: "lrc") { types.append(lrc) }
    if let lrcx = UTType(filenameExtension: "lrcx") { types.append(lrcx) }
    if let ttml = UTType(filenameExtension: "ttml") { types.append(ttml) }
    types.append(.data)
    return types
  }

  var body: some View {
    Group {
      if isOverlay {
        VStack(spacing: 0) {
          overlayHeader
          Divider().opacity(0.35)
          lyricsBodyContent
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background {
          ZStack {
            Rectangle().fill(.ultraThinMaterial)
            (colorScheme == .dark ? Color.black.opacity(0.24) : Color.white.opacity(0.14))
          }
          .ignoresSafeArea()
        }
      } else if embedded {
        lyricsBodyContent
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(Color.clear)
      } else {
        NavigationStack {
          lyricsBodyContent
            .navigationTitle(player?.currentTrack?.title ?? L10n.tr("Lyrics"))
            .modifier(LyricsInlineNavTitleModifier())
            .toolbar {
              if showsOptionsMenu {
                ToolbarItem(placement: .automatic) {
                  lyricsOptionsMenu
                    .disabled(player?.currentTrack == nil)
                }
              }
            }
            .background {
              Button("") {
                if let onDone { onDone() } else { dismiss() }
              }
              .keyboardShortcut(.cancelAction)
              .hidden()
            }
        }
        .background(Color.clear)
      }
    }
    .task(id: loadKey) { await load() }
    .onDisappear {
      autoSearchTask?.cancel()
      translationAutoHideTask?.cancel()
      translationReappearCooldownTask?.cancel()
    }
    .onReceive(NotificationCenter.default.publisher(for: .timbreLyricsDidChange)) { note in
      let changedID = note.object as? String
      if changedID == nil || changedID == player?.currentTrack?.id {
        if let changedID {
          autoSearchedTrackIDs.remove(changedID)
        } else {
          autoSearchedTrackIDs.removeAll()
          lyricsPreferences.reload()
        }
        revision += 1
      }
    }
    .fileImporter(
      isPresented: $showImporter,
      allowedContentTypes: allowedImportContentTypes
    ) { result in
      guard case .success(let url) = result, let id = player?.currentTrack?.id else { return }
      do {
        try store.importLyrics(from: url, trackID: id)
        autoSearchedTrackIDs.remove(id)
        NotificationCenter.default.post(name: .timbreLyricsDidChange, object: id)
        revision += 1
      } catch {
        importError = error.localizedDescription
      }
    }
    .sheet(isPresented: $showCloudSearch) {
      if let track = player?.currentTrack {
        let audioURL = library?.url(for: track)
        let canExport = store.canExportSidecar(for: audioURL)
        CloudLyricsPickerSheet(
          track: track,
          canExportSidecar: canExport,
          preferences: lyricsPreferences
        ) { text, exportSidecar in
          try store.saveImportedLyrics(text: text, trackID: track.id)
          if exportSidecar, let audioURL {
            try store.exportSidecarLyrics(text: text, for: audioURL)
          }
          autoSearchedTrackIDs.insert(track.id)
          NotificationCenter.default.post(name: .timbreLyricsDidChange, object: track.id)
          revision += 1
        }
        .environment(\.languageManager, languageManager)
        .environment(\.locale, languageManager.effectiveLocale)
        .applyTheme(themeManager)
      }
    }
    .alert(
      L10n.tr("Lyrics Action Failed"),
      isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })
    ) {
      Button(L10n.tr("OK"), role: .cancel) {}
    } message: {
      Text(importError ?? "")
    }
    .overlay(alignment: .bottom) {
      if !embedded && !isOverlay && onDone == nil {
        ToastOverlayView()
      }
    }
  }

  private var supportsSidebarHoverTranslationToggle: Bool {
    allowsHoverTranslationToggle ?? (!embedded && !isOverlay)
  }

  private var translationSlideAnimation: Animation {
    reduceMotion
      ? .easeOut(duration: 0.16)
      : .timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.32)
  }

  private func scheduleTranslationAutoHide() {
    translationAutoHideTask?.cancel()
    translationAutoHideTask = Task { @MainActor in
      try? await Task.sleep(for: .seconds(3.5))
      guard !Task.isCancelled else { return }
      slideOutTranslationButton()
    }
  }

  private func slideInTranslationButton() {
    guard supportsSidebarHoverTranslationToggle,
      !isTranslationCooldownActive,
      let lyrics,
      hasTranslation(in: lyrics)
    else { return }

    withAnimation(translationSlideAnimation) {
      isTranslationButtonVisible = true
    }
    scheduleTranslationAutoHide()
  }

  private func slideOutTranslationButton() {
    translationAutoHideTask?.cancel()
    translationAutoHideTask = nil
    withAnimation(translationSlideAnimation) {
      isTranslationButtonVisible = false
    }
  }

  private func handleTranslationButtonTapped() {
    showTranslation.toggle()
    slideOutTranslationButton()

    isTranslationCooldownActive = true
    translationReappearCooldownTask?.cancel()
    translationReappearCooldownTask = Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(1200))
      guard !Task.isCancelled else { return }
      isTranslationCooldownActive = false
      if isPointerInsideLyrics {
        slideInTranslationButton()
      }
    }
  }

  private func hasTranslation(in lyrics: Lyrics) -> Bool {
    if lyrics.lines.contains(where: { line in
      guard let translation = line.translation else { return false }
      return !translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }) {
      return true
    }

    let timedLines = lyrics.lines.compactMap { line -> (TimeInterval, String)? in
      guard let time = line.time else { return nil }
      let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !text.isEmpty else { return nil }
      return (time, text)
    }

    guard timedLines.count >= 2 else { return false }

    let sorted = timedLines.sorted { $0.0 < $1.0 }
    for i in 1..<sorted.count {
      if abs(sorted[i].0 - sorted[i - 1].0) < 0.05 && sorted[i].1 != sorted[i - 1].1 {
        return true
      }
    }
    return false
  }

  private func filteredLinesForDisplay(in lyrics: Lyrics) -> [LyricLine] {
    guard !showTranslation else { return lyrics.lines }

    var kept: [LyricLine] = []
    var lastTime: TimeInterval?
    var lastText: String?

    for line in lyrics.lines {
      let trimmed = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
      if let time = line.time,
        let prevTime = lastTime,
        abs(time - prevTime) < 0.05,
        let prevText = lastText,
        !trimmed.isEmpty,
        trimmed != prevText
      {
        continue
      }
      kept.append(line)
      if let time = line.time, !trimmed.isEmpty {
        lastTime = time
        lastText = trimmed
      }
    }
    return kept
  }

  private var translationFloatingButton: some View {
    let hasTrans = lyrics.map(hasTranslation(in:)) ?? false
    let shouldShow = supportsSidebarHoverTranslationToggle && hasTrans && isTranslationButtonVisible

    return SlidingTranslationButtonHost(
      isVisible: shouldShow,
      reduceMotion: reduceMotion,
      showTranslation: showTranslation,
      accentColor: effectiveHighlightColor,
      helpText: showTranslation ? L10n.tr("Hide Translation") : L10n.tr("Show Translation"),
      action: handleTranslationButtonTapped
    )
    .frame(width: 68, height: 44)
    .padding(.trailing, 8)
    .padding(.bottom, 104)
    .allowsHitTesting(shouldShow)
    .accessibilityHidden(!shouldShow)
  }

  @ViewBuilder
  private var lyricsBodyContent: some View {
    ZStack(alignment: .bottomTrailing) {
      Group {
        if let lyrics {
          if lyrics.isTimed {
            timed(lyrics)
          } else {
            plain(lyrics)
          }
        } else {
          ContentUnavailableView {
            Label(L10n.tr("No Lyrics"), systemImage: "quote.bubble")
          } description: {
            Text(
              L10n.tr(
                "Import a lyrics file, or place a matching one in the same folder."
              ))
          } actions: {
            Button {
              showCloudSearch = true
            } label: {
              Text(L10n.tr("Search Online…"))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(.borderedProminent)
            .disabled(player?.currentTrack == nil)
            Button {
              showImporter = true
            } label: {
              Text(L10n.tr("Import from File…"))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(.bordered)
            .disabled(player?.currentTrack == nil)
          }
          .offset(y: -24)
        }
      }
      .background(Color.clear)

      translationFloatingButton
        .zIndex(12)
    }
    .clipped()
    .onHover { hovering in
      isPointerInsideLyrics = hovering
      if hovering {
        slideInTranslationButton()
      } else {
        slideOutTranslationButton()
      }
    }
    .onChange(of: supportsSidebarHoverTranslationToggle) { _, supported in
      if !supported {
        slideOutTranslationButton()
      }
    }
    .onChange(of: loadKey) { _, _ in
      slideOutTranslationButton()
    }
  }

  private var overlayHeader: some View {
    HStack(spacing: 12) {
      if let track = player?.currentTrack {
        ArtworkView(
          artworkKey: track.artworkKey,
          size: 40,
          cornerRadius: 8
        )
        VStack(alignment: .leading, spacing: 2) {
          Text(track.title)
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
          Text(L10n.displayArtist(track.artist))
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      } else {
        Text(L10n.tr("Lyrics"))
          .font(.headline)
          .frame(maxWidth: .infinity, alignment: .leading)
      }

      if showsOptionsMenu {
        lyricsOptionsMenu
          .labelStyle(.iconOnly)
          .font(.title3)
          .frame(minWidth: 36, minHeight: 36)
          .contentShape(Rectangle())
          .disabled(player?.currentTrack == nil)
          .accessibilityLabel(L10n.tr("Lyrics Options"))
      }

      Button {
        if let onDone { onDone() } else { dismiss() }
      } label: {
        Text(L10n.tr("Done"))
          .font(.subheadline.weight(.semibold))
          .lineLimit(1)
          .fixedSize(horizontal: true, vertical: false)
          .padding(.horizontal, 12)
          .padding(.vertical, 6)
          .background(.regularMaterial, in: Capsule())
      }
      .buttonStyle(.plain)
      .keyboardShortcut(.cancelAction)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
  }

  private var lyricsOptionsMenu: some View {
    Menu(L10n.tr("Lyrics Options"), systemImage: "ellipsis.circle") {
      LyricsMenuContent(
        lyrics: lyrics,
        source: source,
        showImporter: $showImporter,
        showCloudSearch: $showCloudSearch,
        importError: $importError,
        onLyricsChanged: { revision += 1 }
      )
    }
  }

  private func load() async {
    autoSearchTask?.cancel()

    guard let player, let library, let track = player.currentTrack else {
      lyrics = nil
      source = nil
      return
    }

    let enabledCloudIDs = lyricsPreferences.enabledProviderIDsInOrder()
    let bypassLocalForAutoSearch = lyricsPreferences.autoSearchLyrics && !enabledCloudIDs.isEmpty

    if bypassLocalForAutoSearch {
      if let cached = store.lyrics(
        trackID: track.id,
        fileURL: nil,
        embedded: nil,
        trackTitle: track.title,
        trackArtist: track.artist,
        allowLocalSources: false
      ) {
        lyrics = cached.0
        source = cached.1
        return
      }

      if lyrics?.lines.isEmpty ?? true {
        source = nil
      }
      guard !autoSearchedTrackIDs.contains(track.id) else { return }
      autoSearchedTrackIDs.insert(track.id)

      let prefs = lyricsPreferences.searchPreferences(extensions: [])
      let targetTrack = track
      autoSearchTask = Task { @MainActor in
        let cleanedArtist =
          (targetTrack.artist == "Unknown Artist"
            || targetTrack.artist == L10n.tr("Unknown Artist"))
          ? "" : targetTrack.artist
        let query = CloudLyricsQuery(
          title: targetTrack.title,
          artist: cleanedArtist,
          album: targetTrack.album.isEmpty || targetTrack.album == "Unknown Album"
            ? nil : targetTrack.album,
          durationSec: targetTrack.duration > 0 ? targetTrack.duration : nil
        )
        guard !query.isEmpty else { return }
        let service = CloudLyricsService()
        guard
          let response = try? await service.search(
            query: query,
            source: .auto,
            activeExtensions: [],
            preferences: prefs
          )
        else { return }
        guard !Task.isCancelled, player.currentTrack?.id == targetTrack.id else { return }
        guard let best = response.candidates.first else { return }
        let text = best.formattedText(includeTranslation: true)
        guard !text.isEmpty else { return }
        try? store.saveImportedLyrics(text: text, trackID: targetTrack.id)
        if let saved = store.lyrics(
          trackID: targetTrack.id,
          fileURL: nil,
          embedded: nil,
          trackTitle: targetTrack.title,
          trackArtist: targetTrack.artist,
          allowLocalSources: false
        ) {
          lyrics = saved.0
          source = saved.1
        }
        NotificationCenter.default.post(name: .timbreLyricsDidChange, object: targetTrack.id)
        if player.currentTrack?.id == targetTrack.id {
          revision += 1
        }
      }
      return
    }

    let embedded = await library.embeddedLyrics(for: track)
    guard track.id == player.currentTrack?.id else { return }
    let allowLocal = lyricsPreferences.isEnabled(.localFile)
    let found = store.lyrics(
      trackID: track.id,
      fileURL: library.url(for: track),
      embedded: embedded,
      trackTitle: track.title,
      trackArtist: track.artist,
      allowLocalSources: allowLocal
    )
    lyrics = found?.0
    source = found?.1
  }

  private var timedLyricBaseFontSize: CGFloat {
    let base: CGFloat = {
      switch themeManager.settings.lyricsFontSize {
      case .compact: return 17
      case .medium: return 20
      case .large: return 24
      }
    }()
    guard embedded && isFullPlayerLyrics else { return base }
    switch themeManager.settings.lyricsFontSize {
    case .compact: return 24
    case .medium: return 28
    case .large: return 32
    }
  }

  private var plainLyricBaseFontSize: CGFloat {
    let base: CGFloat = {
      switch themeManager.settings.lyricsFontSize {
      case .compact: return 15
      case .medium: return 17
      case .large: return 20
      }
    }()
    guard embedded && isFullPlayerLyrics else { return base }
    switch themeManager.settings.lyricsFontSize {
    case .compact: return 20
    case .medium: return 23
    case .large: return 27
    }
  }

  private var lyricHorizontalAlignment: HorizontalAlignment {
    themeManager.settings.lyricsAlignment == .center ? .center : .leading
  }

  private var lyricFrameAlignment: Alignment {
    themeManager.settings.lyricsAlignment == .center ? .center : .leading
  }

  private var lyricTextAlignment: TextAlignment {
    themeManager.settings.lyricsAlignment == .center ? .center : .leading
  }

  private var lyricScaleAnchor: UnitPoint {
    themeManager.settings.lyricsAlignment == .center ? .center : .leading
  }

  private func timed(_ lyrics: Lyrics) -> some View {
    let displayLines = filteredLinesForDisplay(in: lyrics)
    let displayLyrics = Lyrics(lines: displayLines, isTimed: lyrics.isTimed)

    return TimedLyricsScrollView(
      lyrics: displayLyrics,
      currentTime: player?.currentTime ?? 0,
      showTranslation: showTranslation,
      fontSize: timedLyricBaseFontSize,
      horizontalAlignment: lyricHorizontalAlignment,
      frameAlignment: lyricFrameAlignment,
      textAlignment: lyricTextAlignment,
      scaleAnchor: lyricScaleAnchor,
      accentColor: effectiveHighlightColor,
      animationStyle: themeManager.settings.lyricsAnimationStyle,
      reduceMotion: reduceMotion,
      onSeek: { time in
        player?.seek(to: time)
      }
    )
  }

  private func plain(_ lyrics: Lyrics) -> some View {
    let displayLines = filteredLinesForDisplay(in: lyrics)

    return ScrollView {
      VStack(alignment: lyricHorizontalAlignment, spacing: 10) {
        ForEach(displayLines) { line in
          VStack(alignment: lyricHorizontalAlignment, spacing: 3) {
            Text(line.text)
              .font(.system(size: plainLyricBaseFontSize))
            if showTranslation, let translation = line.translation, !translation.isEmpty {
              Text(translation)
                .font(.system(size: max(12, plainLyricBaseFontSize * 0.8)))
                .foregroundStyle(.secondary)
            }
          }
          .multilineTextAlignment(lyricTextAlignment)
          .frame(maxWidth: .infinity, alignment: lyricFrameAlignment)
        }
      }
      .padding(24)
    }
    .scrollContentBackground(.hidden)
    .scrollIndicators(.never)
    .background(Color.clear)
  }
}

struct LyricsMenuContent: View {
  let lyrics: Lyrics?
  let source: LyricsSource?
  @Binding var showImporter: Bool
  @Binding var showCloudSearch: Bool
  @Binding var importError: String?
  var onLyricsChanged: () -> Void

  @Environment(PlayerController.self) private var player: PlayerController?
  @Environment(LibraryStore.self) private var library: LibraryStore?
  @Environment(\.lyricsStore) private var store
  @Environment(\.themeManager) private var themeManager
  @Environment(\.toastManager) private var toastManager

  var body: some View {
    if let source {
      Label(sourceText(source), systemImage: sourceIcon(source))
    }
    Button(L10n.tr("Search Online…"), systemImage: "magnifyingglass") {
      showCloudSearch = true
    }
    Button(L10n.tr("Import from File…"), systemImage: "doc.badge.plus") {
      showImporter = true
    }
    if let track = player?.currentTrack,
      let fileURL = library?.url(for: track),
      store.canExportSidecar(for: fileURL),
      let exportPayload = currentExportableLyrics(for: track.id)
    {
      Button(L10n.tr("Save lyrics to song folder"), systemImage: "square.and.arrow.down") {
        do {
          try store.exportSidecarLyrics(
            text: exportPayload.text, for: fileURL, format: exportPayload.format)
          toastManager.show(
            L10n.tr("Saved lyrics to song folder."), systemImage: "checkmark.circle.fill")
        } catch {
          importError = error.localizedDescription
        }
      }
    }
    Divider()
    ForEach(LyricsFontSize.allCases) { size in
      Toggle(
        size.displayName,
        isOn: Binding(
          get: { themeManager.settings.lyricsFontSize == size },
          set: { isOn in
            if isOn {
              themeManager.setLyricsFontSize(size)
            }
          }
        )
      )
    }
    Divider()
    ForEach(LyricsAlignment.allCases) { alignment in
      Toggle(
        alignment.displayName,
        isOn: Binding(
          get: { themeManager.settings.lyricsAlignment == alignment },
          set: { isOn in
            if isOn {
              themeManager.setLyricsAlignment(alignment)
            }
          }
        )
      )
    }
    if let id = player?.currentTrack?.id, store.hasImported(trackID: id) {
      Divider()
      Button(L10n.tr("Remove Imported Lyrics"), systemImage: "trash", role: .destructive) {
        store.removeImported(trackID: id)
        NotificationCenter.default.post(name: .timbreLyricsDidChange, object: id)
        onLyricsChanged()
      }
    }
  }

  private func sourceIcon(_ source: LyricsSource) -> String {
    switch source {
    case .imported: "doc.text"
    case .sidecar: "doc.on.doc"
    case .folderMatch: "folder"
    case .embedded: "waveform"
    }
  }

  private func sourceText(_ source: LyricsSource) -> String {
    switch source {
    case .imported: L10n.tr("From the file you imported")
    case .sidecar: L10n.tr("From a file next to the song")
    case .folderMatch: L10n.tr("Matched from song folder")
    case .embedded: L10n.tr("From the song’s tags")
    }
  }

  private func currentExportableLyrics(for trackID: String) -> (text: String, format: LyricsFormat)?
  {
    if let raw = store.rawImportedText(trackID: trackID) {
      let fmt =
        store.importedFormat(trackID: trackID) ?? LyricsDocumentParser.detectFormat(text: raw)
      return (raw, fmt)
    }
    guard let lyrics, !lyrics.lines.isEmpty else { return nil }
    let lrcText = lyrics.lines.map { line in
      if let time = line.time {
        return "\(CloudLyricsFormatter.formatLRCTimestamp(time))\(line.text)"
      }
      return line.text
    }.joined(separator: "\n")
    return (lrcText, .lrc)
  }
}

private struct TimedLyricsScrollView: View {
  let lyrics: Lyrics
  let currentTime: TimeInterval
  let showTranslation: Bool
  let fontSize: CGFloat
  let horizontalAlignment: HorizontalAlignment
  let frameAlignment: Alignment
  let textAlignment: TextAlignment
  let scaleAnchor: UnitPoint
  let accentColor: Color
  let animationStyle: LyricsAnimationStyle
  let reduceMotion: Bool
  let onSeek: (TimeInterval) -> Void

  @State private var isManualScrolling = false
  @State private var scrollGraceTask: Task<Void, Never>?

  private var activeIndex: Int? {
    guard let matchedIndex = lyrics.lineIndex(at: currentTime),
      lyrics.lines.indices.contains(matchedIndex)
    else {
      return nil
    }
    guard let targetTime = lyrics.lines[matchedIndex].time else {
      return matchedIndex
    }
    return lyrics.lines.firstIndex(where: { line in
      guard let lineTime = line.time else { return false }
      return abs(lineTime - targetTime) < 0.02
    }) ?? matchedIndex
  }

  private var activeID: Int? {
    activeIndex.flatMap { idx in
      lyrics.lines.indices.contains(idx) ? lyrics.lines[idx].id : nil
    }
  }

  var body: some View {
    ScrollViewReader { proxy in
      ZStack(alignment: .bottom) {
        scrollContent(proxy: proxy)
          .onChange(of: activeIndex) { _, new in
            guard let new, !isManualScrolling, lyrics.lines.indices.contains(new) else { return }
            withAnimation(scrollAnimation) {
              proxy.scrollTo(lyrics.lines[new].id, anchor: .center)
            }
          }
          .onAppear {
            isManualScrolling = false
            scrollGraceTask?.cancel()
            if let activeID {
              proxy.scrollTo(activeID, anchor: .center)
            }
          }
          .onDisappear {
            scrollGraceTask?.cancel()
          }

        if isManualScrolling, let activeID {
          Button {
            scrollGraceTask?.cancel()
            isManualScrolling = false
            withAnimation(TimbreMotion.panelToggle(reduceMotion: reduceMotion)) {
              proxy.scrollTo(activeID, anchor: .center)
            }
          } label: {
            Image(systemName: "arrow.uturn.backward")
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(Color.primary)
              .frame(width: 36, height: 36)
              .contentShape(Circle())
              .applySyncLyricsCircleGlass(accentColor: accentColor)
          }
          .buttonStyle(.plain)
          .accessibilityLabel(L10n.tr("Sync to current line"))
          .help(L10n.tr("Sync to current line"))
          .padding(.bottom, 20)
          .transition(TimbreMotion.overlayBottomTransition(reduceMotion: reduceMotion))
          .zIndex(10)
        }
      }
      .animation(TimbreMotion.viewSwitch(reduceMotion: reduceMotion), value: isManualScrolling)
    }
  }

  private var scrollAnimation: Animation? {
    guard !reduceMotion else { return nil }
    switch animationStyle {
    case .default:
      return .easeInOut(duration: 0.35)
    case .jellyWave:
      return .spring(response: 0.48, dampingFraction: 0.60, blendDuration: 0.1)
    case .smoothBreath:
      return .easeInOut(duration: 0.55)
    case .springSlide:
      return .spring(response: 0.40, dampingFraction: 0.70)
    }
  }

  private func lineTransitionAnimation(distance: Int) -> Animation? {
    guard !reduceMotion else { return nil }
    switch animationStyle {
    case .default:
      return .easeOut(duration: 0.2)
    case .jellyWave:
      let stagger = min(Double(distance) * 0.025, 0.18)
      return .spring(response: 0.46, dampingFraction: 0.56).delay(stagger)
    case .smoothBreath:
      return .easeInOut(duration: 0.4)
    case .springSlide:
      let stagger = min(Double(distance) * 0.015, 0.10)
      return .spring(response: 0.38, dampingFraction: 0.68).delay(stagger)
    }
  }

  private func opacityForLine(isCurrent: Bool, distance: Int) -> Double {
    switch animationStyle {
    case .default, .springSlide:
      if isCurrent { return 1.0 }
      if distance <= 1 { return 0.56 }
      if distance <= 3 { return 0.36 }
      return 0.22
    case .jellyWave:
      if isCurrent { return 1.0 }
      if distance <= 1 { return 0.52 }
      if distance <= 3 { return 0.32 }
      return 0.18
    case .smoothBreath:
      if isCurrent { return 1.0 }
      if distance <= 1 { return 0.68 }
      if distance <= 3 { return 0.45 }
      return 0.28
    }
  }

  private func scaleForLine(isCurrent: Bool, distance: Int) -> CGFloat {
    guard !reduceMotion else { return 1.0 }
    switch animationStyle {
    case .default, .smoothBreath:
      return isCurrent ? 1.02 : (distance <= 1 ? 0.96 : 0.92)
    case .jellyWave:
      return isCurrent ? 1.06 : (distance <= 1 ? 0.94 : 0.90)
    case .springSlide:
      return isCurrent ? 1.04 : (distance <= 1 ? 0.95 : 0.91)
    }
  }

  private func verticalOffsetForLine(isCurrent: Bool, index: Int, anchorIndex: Int) -> CGFloat {
    guard !reduceMotion else { return 0 }
    switch animationStyle {
    case .jellyWave:
      if isCurrent { return -2 }
      return index > anchorIndex ? 4 : -4
    case .springSlide:
      if isCurrent { return 0 }
      return index > anchorIndex ? 3 : -3
    default:
      return 0
    }
  }

  @ViewBuilder
  private func scrollContent(proxy: ScrollViewProxy) -> some View {
    let baseScroll = ScrollView {
      LazyVStack(alignment: horizontalAlignment, spacing: 18) {
        ForEach(Array(lyrics.lines.enumerated()), id: \.element.id) { index, line in
          let isCurrent = activeIndex == index
          let anchorIndex = activeIndex ?? index
          let distance = abs(index - anchorIndex)
          let lineOpacity = opacityForLine(isCurrent: isCurrent, distance: distance)
          let lineScale = scaleForLine(isCurrent: isCurrent, distance: distance)
          let lineYOffset = verticalOffsetForLine(
            isCurrent: isCurrent, index: index, anchorIndex: anchorIndex)

          VStack(alignment: horizontalAlignment, spacing: 4) {
            lyricTextView(for: line, isCurrent: isCurrent)
              .font(.system(size: fontSize, weight: isCurrent ? .bold : .medium))
            if showTranslation, let translation = line.translation, !translation.isEmpty {
              Text(translation)
                .font(
                  .system(size: max(13, fontSize * 0.76), weight: isCurrent ? .medium : .regular)
                )
                .foregroundStyle(
                  isCurrent ? accentColor.opacity(0.85) : Color.secondary.opacity(0.85))
            }
          }
          .animation(nil, value: isCurrent)
          .opacity(lineOpacity)
          .scaleEffect(lineScale, anchor: scaleAnchor)
          .offset(y: lineYOffset)
          .multilineTextAlignment(textAlignment)
          .frame(maxWidth: .infinity, alignment: frameAlignment)
          .contentShape(Rectangle())
          .animation(lineTransitionAnimation(distance: distance), value: activeIndex)
          .onTapGesture {
            scrollGraceTask?.cancel()
            isManualScrolling = false
            if let time = line.time {
              onSeek(time)
            }
          }
          .id(line.id)
        }
      }
      .padding(.horizontal, 24)
      .padding(.vertical, 36)
      .padding(.bottom, 200)
    }
    .mask(
      LinearGradient(
        stops: [
          .init(color: .clear, location: 0.0),
          .init(color: .black, location: 0.08),
          .init(color: .black, location: 0.90),
          .init(color: .clear, location: 1.0),
        ],
        startPoint: .top,
        endPoint: .bottom
      )
    )
    .scrollContentBackground(.hidden)
    .scrollIndicators(.never)
    .background(Color.clear)

    if #available(macOS 15.0, *) {
      baseScroll.onScrollPhaseChange { _, newPhase in
        if newPhase == .interacting || newPhase == .decelerating {
          beginManualScrollGrace(proxy: proxy)
        }
      }
    } else {
      baseScroll.simultaneousGesture(
        DragGesture(minimumDistance: 6).onChanged { _ in
          beginManualScrollGrace(proxy: proxy)
        }
      )
    }
  }

  private func lyricTextView(for line: LyricLine, isCurrent: Bool) -> Text {
    if line.text.isEmpty && line.syllables.isEmpty {
      return Text("♪").foregroundStyle(isCurrent ? accentColor : Color.secondary)
    }
    guard isCurrent, !line.syllables.isEmpty else {
      return Text(line.text)
        .foregroundStyle(isCurrent ? accentColor : Color.secondary)
    }
    return line.syllables.reduce(Text("")) { partial, syllable in
      let sung = currentTime >= syllable.start
      let piece = Text(syllable.text)
        .foregroundStyle(sung ? accentColor : accentColor.opacity(0.45))
      return partial + piece
    }
  }

  private func beginManualScrollGrace(proxy: ScrollViewProxy) {
    isManualScrolling = true
    scrollGraceTask?.cancel()
    scrollGraceTask = Task { @MainActor in
      try? await Task.sleep(for: .seconds(3.5))
      guard !Task.isCancelled else { return }
      isManualScrolling = false
      if let targetID = activeID {
        withAnimation(scrollAnimation) {
          proxy.scrollTo(targetID, anchor: .center)
        }
      }
    }
  }
}

extension View {
  @ViewBuilder
  fileprivate func applySyncLyricsCircleGlass(accentColor: Color) -> some View {
    if #available(macOS 26.0, *) {
      self
        .glassEffect(.regular.interactive(), in: .circle)
        .overlay {
          Circle()
            .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
            .allowsHitTesting(false)
        }
    } else {
      self
        .background(.regularMaterial, in: Circle())
        .overlay {
          Circle()
            .strokeBorder(accentColor.opacity(0.35), lineWidth: 0.75)
            .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.16), radius: 8, y: 3)
    }
  }
}

private struct SlidingTranslationButtonHost: NSViewRepresentable {
  let isVisible: Bool
  let reduceMotion: Bool
  let showTranslation: Bool
  let accentColor: Color
  let helpText: String
  let action: () -> Void

  func makeNSView(context: Context) -> TranslationSlideContainerView {
    let view = TranslationSlideContainerView()
    view.onAction = action
    view.update(
      isVisible: isVisible,
      reduceMotion: reduceMotion,
      showTranslation: showTranslation,
      accentColor: accentColor,
      helpText: helpText,
      animated: false
    )
    return view
  }

  func updateNSView(_ nsView: TranslationSlideContainerView, context: Context) {
    nsView.onAction = action
    nsView.update(
      isVisible: isVisible,
      reduceMotion: reduceMotion,
      showTranslation: showTranslation,
      accentColor: accentColor,
      helpText: helpText,
      animated: true
    )
  }
}

private final class TranslationSlideContainerView: NSView {
  var onAction: (() -> Void)?
  private let hostingView: NSHostingView<TranslationButtonLabel>
  private var lastVisible: Bool?
  private var isLaidOutOnce = false

  override init(frame frameRect: NSRect) {
    self.hostingView = NSHostingView(
      rootView: TranslationButtonLabel(showTranslation: true, accentColor: .accentColor)
    )
    super.init(frame: frameRect)
    wantsLayer = true
    layer?.masksToBounds = true

    hostingView.translatesAutoresizingMaskIntoConstraints = false
    addSubview(hostingView)
    NSLayoutConstraint.activate([
      hostingView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
      hostingView.centerYAnchor.constraint(equalTo: centerYAnchor),
      hostingView.widthAnchor.constraint(equalToConstant: 36),
      hostingView.heightAnchor.constraint(equalToConstant: 36),
    ])

    let click = NSClickGestureRecognizer(target: self, action: #selector(handleClick))
    addGestureRecognizer(click)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  @objc private func handleClick() {
    onAction?()
  }

  override func layout() {
    super.layout()
    if !isLaidOutOnce, let visible = lastVisible {
      isLaidOutOnce = true
      applyTransform(visible: visible, animated: false)
    }
  }

  func update(
    isVisible: Bool,
    reduceMotion: Bool,
    showTranslation: Bool,
    accentColor: Color,
    helpText: String,
    animated: Bool
  ) {
    hostingView.rootView = TranslationButtonLabel(
      showTranslation: showTranslation,
      accentColor: accentColor
    )
    toolTip = helpText
    setAccessibilityLabel(helpText)

    let visibilityChanged = lastVisible != isVisible
    lastVisible = isVisible

    guard isLaidOutOnce else {
      applyTransform(visible: isVisible, animated: false)
      return
    }

    if visibilityChanged {
      applyTransform(visible: isVisible, animated: animated && !reduceMotion)
    }
  }

  private func applyTransform(visible: Bool, animated: Bool) {
    guard let layer = hostingView.layer else { return }
    let hiddenOffsetX: CGFloat = bounds.width > 0 ? bounds.width : 68
    let targetTransform = CATransform3DMakeTranslation(visible ? 0 : hiddenOffsetX, 0, 0)
    let targetOpacity: Float = visible ? 1.0 : 0.0

    if !animated {
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      layer.transform = targetTransform
      layer.opacity = targetOpacity
      CATransaction.commit()
      return
    }

    let slideAnim = CABasicAnimation(keyPath: "transform")
    slideAnim.fromValue = layer.presentation()?.transform ?? layer.transform
    slideAnim.toValue = targetTransform
    slideAnim.duration = visible ? 0.34 : 0.28
    slideAnim.timingFunction = CAMediaTimingFunction(
      controlPoints: visible ? 0.22 : 0.4,
      visible ? 1.0 : 0.0,
      visible ? 0.36 : 1.0,
      1.0
    )

    let fadeAnim = CABasicAnimation(keyPath: "opacity")
    fadeAnim.fromValue = layer.presentation()?.opacity ?? layer.opacity
    fadeAnim.toValue = targetOpacity
    fadeAnim.duration = visible ? 0.20 : 0.24
    fadeAnim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)

    layer.transform = targetTransform
    layer.opacity = targetOpacity
    layer.add(slideAnim, forKey: "slideX")
    layer.add(fadeAnim, forKey: "fadeOpacity")
  }
}

private struct TranslationButtonLabel: View {
  let showTranslation: Bool
  let accentColor: Color

  var body: some View {
    Image(systemName: showTranslation ? "character.bubble.fill" : "character.bubble")
      .font(.subheadline.weight(.semibold))
      .foregroundStyle(showTranslation ? accentColor : Color.primary)
      .frame(width: 36, height: 36)
      .contentShape(Circle())
      .applySyncLyricsCircleGlass(accentColor: accentColor)
  }
}

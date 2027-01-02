import CoreText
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

enum LyricsTranslationKeys {
  static let showTranslation = "timbre.lyrics.showTranslation"
  static let onlyCurrentLineTranslation = "timbre.lyrics.onlyCurrentLineTranslation"
  static let dimNonHighlightedLines = "timbre.lyrics.dimNonHighlightedLines"
}

enum SyllableAnimationStyle: String, CaseIterable, Identifiable {
  case standard
  case bouncingNotes
  case glowPulse

  var id: String { rawValue }

  var title: String {
    switch self {
    case .standard:
      return L10n.tr("Default")
    case .bouncingNotes:
      return L10n.tr("Bouncing Notes")
    case .glowPulse:
      return L10n.tr("Soft Glow")
    }
  }

  static let storageKey = "timbre.lyrics.syllableAnimationStyle"

  static var current: SyllableAnimationStyle {
    get {
      let raw = UserDefaults.standard.string(forKey: storageKey) ?? ""
      return SyllableAnimationStyle(rawValue: raw) ?? .standard
    }
    set {
      UserDefaults.standard.set(newValue.rawValue, forKey: storageKey)
      NotificationCenter.default.post(
        name: .timbreSyllableAnimationStyleDidChange, object: newValue.rawValue)
    }
  }
}

extension Notification.Name {
  static let timbreSyllableAnimationStyleDidChange = Notification.Name(
    "timbreSyllableAnimationStyleDidChange")
}

struct LyricsView: View {
  var embedded = false
  var isOverlay = false
  var isTransitioning = false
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

  @AppStorage(LyricsTranslationKeys.showTranslation) private var showTranslation = true
  @AppStorage(LyricsTranslationKeys.onlyCurrentLineTranslation) private
    var onlyCurrentLineTranslation = false
  @AppStorage(LyricsTranslationKeys.dimNonHighlightedLines) private var dimNonHighlightedLines =
    false
  @AppStorage(SyllableAnimationStyle.storageKey) private var syllableAnimationRaw =
    SyllableAnimationStyle.standard.rawValue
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
    guard !isTransitioning,
      supportsSidebarHoverTranslationToggle,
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
      if isPointerInsideLyrics && !isTransitioning {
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
    let shouldShow =
      !isTransitioning && supportsSidebarHoverTranslationToggle && hasTrans
      && isTranslationButtonVisible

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
      if hovering && !isTransitioning {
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
    .onChange(of: isTransitioning) { _, transitioning in
      if transitioning {
        slideOutTranslationButton()
      } else if isPointerInsideLyrics {
        slideInTranslationButton()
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

    let syllableStyle = SyllableAnimationStyle(rawValue: syllableAnimationRaw) ?? .standard
    return TimedLyricsScrollView(
      lyrics: displayLyrics,
      currentTime: player?.currentTime ?? 0,
      isPlaying: player?.isPlaying ?? false,
      isTransitioning: isTransitioning,
      showTranslation: showTranslation,
      onlyCurrentLineTranslation: onlyCurrentLineTranslation,
      dimNonHighlightedLines: dimNonHighlightedLines,
      fontSize: timedLyricBaseFontSize,
      horizontalAlignment: lyricHorizontalAlignment,
      frameAlignment: lyricFrameAlignment,
      textAlignment: lyricTextAlignment,
      scaleAnchor: lyricScaleAnchor,
      accentColor: effectiveHighlightColor,
      animationStyle: themeManager.settings.lyricsAnimationStyle,
      syllableStyle: syllableStyle,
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

private struct LyricDisplayGroup: Identifiable {
  let id: Int
  let primary: LyricLine
  let nextLineStart: TimeInterval?
  let translations: [String]
}

private func buildLyricDisplayGroups(from lines: [LyricLine]) -> [LyricDisplayGroup] {
  var groups: [LyricDisplayGroup] = []
  var i = 0

  while i < lines.count {
    let base = lines[i]
    let baseTrimmed = base.text.trimmingCharacters(in: .whitespacesAndNewlines)
    var translations: [String] = []

    if let t = base.translation {
      let trimmedT = t.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmedT.isEmpty, !translations.contains(trimmedT) {
        translations.append(trimmedT)
      }
    }

    var j = i + 1
    if let baseTime = base.time {
      while j < lines.count,
        let nextTime = lines[j].time,
        abs(nextTime - baseTime) < 0.05
      {
        let candidate = lines[j]
        let candTrimmed = candidate.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !candTrimmed.isEmpty, candTrimmed != baseTrimmed, !translations.contains(candTrimmed) {
          translations.append(candTrimmed)
        }
        if let extraT = candidate.translation {
          let trimmedExtra = extraT.trimmingCharacters(in: .whitespacesAndNewlines)
          if !trimmedExtra.isEmpty, !translations.contains(trimmedExtra) {
            translations.append(trimmedExtra)
          }
        }
        j += 1
      }
    }

    let nextStart = j < lines.count ? lines[j].time : nil
    groups.append(
      LyricDisplayGroup(
        id: base.id,
        primary: base,
        nextLineStart: nextStart,
        translations: translations
      )
    )
    i = j
  }

  return groups
}

private struct TimedLyricsScrollView: View {
  let lyrics: Lyrics
  let currentTime: TimeInterval
  let isPlaying: Bool
  let isTransitioning: Bool
  let showTranslation: Bool
  let onlyCurrentLineTranslation: Bool
  let dimNonHighlightedLines: Bool
  let fontSize: CGFloat
  let horizontalAlignment: HorizontalAlignment
  let frameAlignment: Alignment
  let textAlignment: TextAlignment
  let scaleAnchor: UnitPoint
  let accentColor: Color
  let animationStyle: LyricsAnimationStyle
  let syllableStyle: SyllableAnimationStyle
  let reduceMotion: Bool
  let onSeek: (TimeInterval) -> Void

  @State private var isManualScrolling = false
  @State private var isReturnButtonVisible = false
  @State private var scrollButtonShowTask: Task<Void, Never>?
  @State private var scrollButtonHideTask: Task<Void, Never>?

  private var displayGroups: [LyricDisplayGroup] {
    buildLyricDisplayGroups(from: lyrics.lines)
  }

  private var activeGroupIndex: Int? {
    let groups = displayGroups
    guard !groups.isEmpty else { return nil }

    let timedIndices = groups.enumerated().compactMap { idx, group -> (Int, TimeInterval)? in
      guard let t = group.primary.time else { return nil }
      return (idx, t)
    }
    guard !timedIndices.isEmpty else { return nil }

    var matched: Int? = nil
    for (idx, t) in timedIndices {
      if t <= currentTime + 0.02 {
        matched = idx
      } else {
        break
      }
    }
    return matched
  }

  private var activeID: Int? {
    activeGroupIndex.flatMap { idx in
      displayGroups.indices.contains(idx) ? displayGroups[idx].id : nil
    }
  }

  var body: some View {
    ScrollViewReader { proxy in
      ZStack(alignment: .bottom) {
        scrollContent(proxy: proxy)
          .onChange(of: activeGroupIndex) { _, new in
            guard !isTransitioning, let new, !isManualScrolling, displayGroups.indices.contains(new)
            else { return }
            withAnimation(scrollAnimation) {
              proxy.scrollTo(displayGroups[new].id, anchor: .center)
            }
          }
          .onAppear {
            isManualScrolling = false
            isReturnButtonVisible = false
            scrollButtonShowTask?.cancel()
            scrollButtonHideTask?.cancel()
            if let activeID {
              proxy.scrollTo(activeID, anchor: .center)
            }
          }
          .onDisappear {
            scrollButtonShowTask?.cancel()
            scrollButtonHideTask?.cancel()
          }

        if isReturnButtonVisible, let activeID {
          Button {
            scrollButtonShowTask?.cancel()
            scrollButtonHideTask?.cancel()
            isReturnButtonVisible = false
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
          .padding(.bottom, 46)
          .transition(TimbreMotion.overlayBottomTransition(reduceMotion: reduceMotion))
          .zIndex(10)
        }
      }
      .animation(TimbreMotion.viewSwitch(reduceMotion: reduceMotion), value: isReturnButtonVisible)
    }
  }

  private var scrollAnimation: Animation? {
    guard !reduceMotion && !isTransitioning else { return nil }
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

  @ViewBuilder
  private func scrollContent(proxy: ScrollViewProxy) -> some View {
    let groups = displayGroups
    let baseScroll = ScrollView {
      VStack(alignment: horizontalAlignment, spacing: 22) {
        ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
          let line = group.primary
          let isCurrent = activeGroupIndex == index
          let isSyllableCurrent = isCurrent && !line.syllables.isEmpty
          let anchorIndex = activeGroupIndex ?? index
          let distance = abs(index - anchorIndex)
          let lineOpacity =
            isSyllableCurrent ? 1.0 : opacityForLine(isCurrent: isCurrent, distance: distance)
          let lineScale =
            isSyllableCurrent ? 1.0 : scaleForLine(isCurrent: isCurrent, distance: distance)
          let shouldShowLineTranslation =
            showTranslation && (!onlyCurrentLineTranslation || isCurrent)

          VStack(alignment: horizontalAlignment, spacing: 8) {
            LyricLineRowView(
              line: line,
              nextLineStart: group.nextLineStart,
              currentTime: isCurrent ? currentTime : 0,
              isPlaying: isCurrent && isPlaying,
              isTransitioning: isTransitioning,
              isCurrent: isCurrent,
              dimNonHighlightedLines: dimNonHighlightedLines,
              fontSize: fontSize,
              horizontalAlignment: horizontalAlignment,
              textAlignment: textAlignment,
              accentColor: accentColor,
              syllableStyle: syllableStyle,
              reduceMotion: reduceMotion
            )
            .frame(maxWidth: .infinity, alignment: frameAlignment)
            .fixedSize(horizontal: false, vertical: true)
            .layoutPriority(2)

            if shouldShowLineTranslation, !group.translations.isEmpty {
              VStack(alignment: horizontalAlignment, spacing: 4) {
                ForEach(Array(group.translations.enumerated()), id: \.offset) { _, translation in
                  Text(translation)
                    .font(
                      .system(
                        size: max(13, fontSize * 0.74),
                        weight: isCurrent ? .semibold : .regular
                      )
                    )
                    .foregroundStyle(
                      isCurrent ? accentColor.opacity(0.92) : Color.secondary.opacity(0.78)
                    )
                    .multilineTextAlignment(textAlignment)
                    .frame(maxWidth: .infinity, alignment: frameAlignment)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                }
              }
              .transition(onlyCurrentLineTranslation ? .identity : .opacity)
              .transaction { tx in
                if onlyCurrentLineTranslation {
                  tx.animation = nil
                }
              }
            }
          }
          .animation(
            (reduceMotion || isTransitioning) ? nil : .easeInOut(duration: 0.2), value: isCurrent)
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: frameAlignment)
          .opacity(lineOpacity)
          .scaleEffect(isSyllableCurrent ? 1.0 : lineScale, anchor: scaleAnchor)
          .contentShape(Rectangle())
          .animation(
            (reduceMotion || isTransitioning || isSyllableCurrent) ? nil : scrollAnimation,
            value: activeGroupIndex
          )
          .onTapGesture {
            scrollButtonShowTask?.cancel()
            scrollButtonHideTask?.cancel()
            isReturnButtonVisible = false
            isManualScrolling = false
            if let time = line.time {
              onSeek(time)
            }
          }
          .id(group.id)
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

    baseScroll.onScrollPhaseChange { _, newPhase in
      if !isTransitioning && (newPhase == .interacting || newPhase == .decelerating) {
        beginManualScrollGrace(proxy: proxy)
      }
    }
  }

  private func beginManualScrollGrace(proxy: ScrollViewProxy) {
    isManualScrolling = true
    if isReturnButtonVisible {
      scheduleReturnButtonAutoHide(proxy: proxy)
      return
    }
    scrollButtonShowTask?.cancel()
    scrollButtonShowTask = Task { @MainActor in
      try? await Task.sleep(for: .seconds(1.5))
      guard !Task.isCancelled, isManualScrolling else { return }
      isReturnButtonVisible = true
      scheduleReturnButtonAutoHide(proxy: proxy)
    }
  }

  private func scheduleReturnButtonAutoHide(proxy: ScrollViewProxy) {
    scrollButtonHideTask?.cancel()
    scrollButtonHideTask = Task { @MainActor in
      try? await Task.sleep(for: .seconds(3.5))
      guard !Task.isCancelled else { return }
      isReturnButtonVisible = false
      isManualScrolling = false
      if let activeID {
        withAnimation(TimbreMotion.panelToggle(reduceMotion: reduceMotion)) {
          proxy.scrollTo(activeID, anchor: .center)
        }
      }
    }
  }
}

private struct LyricLineRowView: View {
  let line: LyricLine
  let nextLineStart: TimeInterval?
  let currentTime: TimeInterval
  let isPlaying: Bool
  let isTransitioning: Bool
  let isCurrent: Bool
  let dimNonHighlightedLines: Bool
  let fontSize: CGFloat
  let horizontalAlignment: HorizontalAlignment
  let textAlignment: TextAlignment
  let accentColor: Color
  let syllableStyle: SyllableAnimationStyle
  let reduceMotion: Bool

  private var inactiveColor: Color {
    dimNonHighlightedLines ? Color.secondary.opacity(0.78) : Color.secondary
  }

  var body: some View {
    if line.text.isEmpty && line.syllables.isEmpty {
      Text("♪")
        .font(.system(size: fontSize, weight: isCurrent ? .bold : .medium))
        .foregroundStyle(isCurrent ? accentColor : inactiveColor)
        .transaction { $0.animation = nil }
    } else if isCurrent && !line.syllables.isEmpty {
      SmoothSyllableLineView(
        line: line,
        nextLineStart: nextLineStart,
        targetTime: currentTime,
        isPlaying: isPlaying,
        isTransitioning: isTransitioning,
        fontSize: fontSize,
        alignment: horizontalAlignment,
        accentColor: accentColor,
        syllableStyle: syllableStyle,
        reduceMotion: reduceMotion
      )
    } else {
      Text(line.text)
        .font(.system(size: fontSize, weight: isCurrent ? .bold : .medium))
        .foregroundStyle(isCurrent ? accentColor : inactiveColor)
        .transaction { $0.animation = nil }
    }
  }
}

private struct SmoothSyllableLineView: View {
  let line: LyricLine
  let nextLineStart: TimeInterval?
  let targetTime: TimeInterval
  let isPlaying: Bool
  let isTransitioning: Bool
  let fontSize: CGFloat
  let alignment: HorizontalAlignment
  let accentColor: Color
  let syllableStyle: SyllableAnimationStyle
  let reduceMotion: Bool

  @State private var displayTime: TimeInterval = 0
  @State private var lastAnchorDate: Date?
  @State private var lineEnteredDate: Date?

  var body: some View {
    TimelineView(.animation(paused: !isPlaying || isTransitioning)) { context in
      let effectiveTime = computeEffectiveTime(now: context.date)
      let entranceProgress = computeEntranceProgress(now: context.date)
      SyllableCanvasLineView(
        line: line,
        nextLineStart: nextLineStart,
        currentTime: effectiveTime,
        entranceProgress: entranceProgress,
        isTransitioning: isTransitioning,
        fontSize: fontSize,
        alignment: alignment,
        accentColor: accentColor,
        syllableStyle: syllableStyle,
        reduceMotion: reduceMotion
      )
    }
    .onAppear {
      displayTime = targetTime
      lastAnchorDate = Date()
      lineEnteredDate = Date()
    }
    .onChange(of: line.id) { _, _ in
      displayTime = targetTime
      lastAnchorDate = Date()
      lineEnteredDate = Date()
    }
    .onChange(of: targetTime) { _, newTime in
      if newTime < displayTime - 0.25 || newTime > displayTime + 1.5 {
        displayTime = newTime
      } else if newTime > displayTime {
        displayTime = max(displayTime, newTime)
      }
      lastAnchorDate = Date()
    }
  }

  private func computeEntranceProgress(now: Date) -> Double {
    guard syllableStyle != .standard, !reduceMotion, !isTransitioning,
      let entered = lineEnteredDate
    else {
      return 1.0
    }
    let elapsed = max(0, now.timeIntervalSince(entered))
    let t = min(max(elapsed / 0.26, 0), 1)
    return 1.0 - pow(1.0 - t, 3.0)
  }

  private func computeEffectiveTime(now: Date) -> TimeInterval {
    guard isPlaying && !isTransitioning else { return targetTime }
    let base = max(displayTime, targetTime)
    guard let anchor = lastAnchorDate else { return base }
    let dt = max(0, min(now.timeIntervalSince(anchor), 0.16))
    let extrapolated = base + dt
    let upperBound: TimeInterval = {
      if let nextStart = nextLineStart, nextStart > targetTime {
        return min(nextStart, targetTime + 0.65)
      }
      if let end = line.endTime, end > targetTime {
        return min(end, targetTime + 0.65)
      }
      return targetTime + 0.45
    }()
    return min(extrapolated, upperBound)
  }
}

private struct SyllableCanvasLineView: View {
  let line: LyricLine
  let nextLineStart: TimeInterval?
  let currentTime: TimeInterval
  let entranceProgress: Double
  let isTransitioning: Bool
  let fontSize: CGFloat
  let alignment: HorizontalAlignment
  let accentColor: Color
  let syllableStyle: SyllableAnimationStyle
  let reduceMotion: Bool

  var body: some View {
    let resolvedAccent = resolvedDisplayColor(accentColor)
    let font = Font.system(size: fontSize, weight: .bold)
    let baseColor = resolvedAccent.opacity(0.36)
    let activeColor = resolvedAccent
    let syllables = line.syllables
    let isBouncing = syllableStyle == .bouncingNotes
    let isGlowPulse = syllableStyle == .glowPulse
    let usesRichSweep = (isBouncing || isGlowPulse) && !isTransitioning
    let clampedEntrance = min(max(entranceProgress, 0), 1)
    let lineSweepFront = computeLineSweepFront(syllables: syllables)

    SyllableFlowLayout(
      alignment: alignment,
      lineSpacing: 4,
      syllables: syllables
    ) {
      ForEach(Array(syllables.enumerated()), id: \.offset) { idx, syl in
        let progress = syllableProgress(at: idx, in: syllables, smooth: usesRichSweep)
        let isActiveSyllable = progress > 0.001 && progress < 0.999
        let liftY: CGFloat =
          (isBouncing && !reduceMotion && !isTransitioning) ? (-2.2 * sin(progress * .pi)) : 0
        let glowOpacity: Double = {
          guard !reduceMotion && !isTransitioning else { return 0 }
          if isGlowPulse {
            if isActiveSyllable { return 0.52 * sin(progress * .pi) }
            if progress >= 0.999 { return 0.10 }
            return 0
          }
          if isBouncing && isActiveSyllable {
            return 0.34 * sin(progress * .pi)
          }
          return 0
        }()
        let glowRadius: CGFloat = isGlowPulse ? 6 : (isBouncing ? 3 : 0)
        let featherW: CGFloat = isGlowPulse ? 14 : (isBouncing ? 8 : 0)

        SyllableHighlightTokenView(
          text: syl.text,
          progress: progress,
          font: font,
          baseColor: baseColor,
          activeColor: activeColor,
          glowColor: resolvedAccent,
          glowOpacity: glowOpacity,
          glowRadius: glowRadius,
          featherWidth: featherW,
          featherEdges: usesRichSweep,
          continuousGlowSweep: isGlowPulse && !reduceMotion && !isTransitioning,
          lineSweepFront: lineSweepFront,
          syllableIndex: idx,
          syllableCount: syllables.count
        )
        .offset(y: liftY)
      }
    }
    .offset(y: (usesRichSweep && !reduceMotion) ? (1.0 - clampedEntrance) * 6 : 0)
    .opacity((usesRichSweep && !reduceMotion) ? (0.55 + 0.45 * clampedEntrance) : 1.0)
    .frame(maxWidth: .infinity, alignment: alignment == .center ? .center : .leading)
    .fixedSize(horizontal: false, vertical: true)
  }

  private func computeLineSweepFront(syllables: [LyricSyllable]) -> Double {
    guard !syllables.isEmpty else { return 0 }
    var acc: Double = 0
    for idx in syllables.indices {
      let p = syllableProgress(at: idx, in: syllables, smooth: true)
      acc += p
      if p < 0.999 {
        break
      }
    }
    return min(max(acc / Double(syllables.count), 0), 1)
  }

  private func resolvedDisplayColor(_ color: Color) -> Color {
    #if canImport(AppKit)
      let nsColor = NSColor(color).usingColorSpace(.sRGB) ?? NSColor(color)
      return Color(
        red: Double(nsColor.redComponent),
        green: Double(nsColor.greenComponent),
        blue: Double(nsColor.blueComponent),
        opacity: Double(nsColor.alphaComponent)
      )
    #else
      return color
    #endif
  }

  private func syllableProgress(at index: Int, in syllables: [LyricSyllable], smooth: Bool)
    -> Double
  {
    let syl = syllables[index]
    let start = syl.start
    let nextStart = index + 1 < syllables.count ? syllables[index + 1].start : nil
    if let nextStart, currentTime >= nextStart {
      return 1
    }
    let fallbackEnd = nextStart ?? nextLineStart ?? line.endTime ?? (start + 0.55)
    let end = max(start + 0.08, syl.end ?? fallbackEnd)

    if currentTime <= start { return 0 }
    if currentTime >= end { return 1 }
    let raw = (currentTime - start) / (end - start)
    let clamped = min(max(raw, 0), 1)
    if smooth {
      return clamped * clamped * (3 - 2 * clamped)
    }
    return clamped
  }
}

private struct SyllableHighlightTokenView: View {
  let text: String
  let progress: Double
  let font: Font
  let baseColor: Color
  let activeColor: Color
  let glowColor: Color
  let glowOpacity: Double
  let glowRadius: CGFloat
  let featherWidth: CGFloat
  let featherEdges: Bool
  let continuousGlowSweep: Bool
  let lineSweepFront: Double
  let syllableIndex: Int
  let syllableCount: Int

  var body: some View {
    let clampedP = min(max(progress, 0), 1)
    let activeFeatherW: CGFloat =
      (featherEdges && clampedP > 0.02 && clampedP < 0.98) ? featherWidth : 0
    let tokenRangeStart = syllableCount > 0 ? Double(syllableIndex) / Double(syllableCount) : 0
    let tokenRangeEnd = syllableCount > 0 ? Double(syllableIndex + 1) / Double(syllableCount) : 1
    let bandHalfWidth: Double = 0.14
    let distToFront = abs(lineSweepFront - ((tokenRangeStart + tokenRangeEnd) * 0.5))
    let continuousGlowStrength: Double = {
      guard continuousGlowSweep, lineSweepFront > 0.005, lineSweepFront < 0.995 else { return 0 }
      let falloff = max(0, 1.0 - distToFront / bandHalfWidth)
      return (falloff * falloff) * 0.42
    }()

    ZStack(alignment: .leading) {
      Text(text)
        .font(font)
        .foregroundStyle(baseColor)
        .fixedSize(horizontal: true, vertical: true)

      if continuousGlowStrength > 0.01 {
        Text(text)
          .font(font)
          .foregroundStyle(.clear)
          .shadow(color: glowColor.opacity(continuousGlowStrength * 0.65), radius: 8, x: 0, y: 0)
          .fixedSize(horizontal: true, vertical: true)
          .allowsHitTesting(false)
      }

      if clampedP > 0 {
        Text(text)
          .font(font)
          .foregroundStyle(activeColor)
          .shadow(color: glowColor.opacity(glowOpacity), radius: glowRadius, x: 0, y: 0)
          .fixedSize(horizontal: true, vertical: true)
          .mask(alignment: .leading) {
            if featherEdges {
              GeometryReader { geo in
                let totalW = geo.size.width
                let fillW = totalW * clampedP
                HStack(spacing: 0) {
                  Rectangle()
                    .frame(
                      width: max(0, fillW - activeFeatherW * 0.5), height: geo.size.height + 24)
                  if activeFeatherW > 0 {
                    LinearGradient(
                      stops: [
                        .init(color: .white, location: 0.0),
                        .init(color: .white.opacity(0.55), location: 0.55),
                        .init(color: .clear, location: 1.0),
                      ],
                      startPoint: .leading,
                      endPoint: .trailing
                    )
                    .frame(width: activeFeatherW, height: geo.size.height + 24)
                  }
                }
                .offset(y: -12)
              }
            } else {
              Rectangle()
                .scaleEffect(x: clampedP, y: 1, anchor: .leading)
            }
          }
      }
    }
  }
}

private struct SyllableFlowLayout: Layout {
  let alignment: HorizontalAlignment
  let lineSpacing: CGFloat
  let syllables: [LyricSyllable]

  func sizeThatFits(
    proposal: ProposedViewSize,
    subviews: Subviews,
    cache: inout ()
  ) -> CGSize {
    let wrapWidth = effectiveWrapWidth(proposalWidth: proposal.width)
    let rows = computeRows(maxWidth: wrapWidth, subviews: subviews)
    guard !rows.isEmpty else { return CGSize(width: wrapWidth, height: 0) }
    let totalHeight =
      rows.reduce(0) { $0 + $1.height } + lineSpacing * CGFloat(max(rows.count - 1, 0))
    return CGSize(width: ceil(wrapWidth), height: ceil(totalHeight))
  }

  func placeSubviews(
    in bounds: CGRect,
    proposal: ProposedViewSize,
    subviews: Subviews,
    cache: inout ()
  ) {
    let wrapWidth = effectiveWrapWidth(proposalWidth: bounds.width)
    let rows = computeRows(maxWidth: wrapWidth, subviews: subviews)
    var y = bounds.minY
    for (rowIdx, row) in rows.enumerated() {
      if rowIdx > 0 { y += lineSpacing }
      let rowWidth = row.width
      var x: CGFloat = {
        switch alignment {
        case .center:
          return bounds.minX + max(0, (bounds.width - rowWidth) / 2)
        case .trailing:
          return bounds.maxX - rowWidth
        default:
          return bounds.minX
        }
      }()
      for item in row.items {
        let size = CGSize(width: item.width, height: item.height)
        subviews[item.index].place(
          at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
          proposal: ProposedViewSize(width: size.width, height: size.height)
        )
        x += size.width
      }
      y += row.height
    }
  }

  private func effectiveWrapWidth(proposalWidth: CGFloat?) -> CGFloat {
    if let w = proposalWidth, w.isFinite, w > 40 {
      return max(40, w)
    }
    return 200
  }

  private struct RowItem {
    let index: Int
    let width: CGFloat
    let height: CGFloat
  }

  private struct Row {
    var items: [RowItem] = []
    var width: CGFloat = 0
    var height: CGFloat = 0
  }

  private func computeRows(maxWidth: CGFloat, subviews: Subviews) -> [Row] {
    guard !subviews.isEmpty else { return [] }
    let sizes: [CGSize] = subviews.map { $0.sizeThatFits(.unspecified) }

    var groups: [[Int]] = []
    var i = 0
    while i < sizes.count {
      var end = i + 1
      let startsSpace = i < syllables.count && (syllables[i].text.first?.isWhitespace == true)
      if !startsSpace {
        while end < syllables.count {
          let t = syllables[end].text
          if t.first?.isWhitespace == true || t.first?.isNewline == true {
            break
          }
          end += 1
        }
      }
      groups.append(Array(i..<end))
      i = end
    }

    var rows: [Row] = []
    var current = Row()

    for group in groups {
      let groupWidth = group.reduce(0) { $0 + sizes[$1].width }
      let groupHeight = group.map { sizes[$0].height }.max() ?? 0

      if groupWidth > maxWidth && group.count > 1 {
        for idx in group {
          let w = sizes[idx].width
          let h = sizes[idx].height
          if !current.items.isEmpty && (current.width + w) > maxWidth {
            rows.append(current)
            current = Row()
          }
          current.items.append(RowItem(index: idx, width: w, height: h))
          current.width += w
          current.height = max(current.height, h)
        }
        continue
      }

      if !current.items.isEmpty && (current.width + groupWidth) > maxWidth {
        rows.append(current)
        current = Row()
      }
      for idx in group {
        current.items.append(
          RowItem(index: idx, width: sizes[idx].width, height: sizes[idx].height))
      }
      current.width += groupWidth
      current.height = max(current.height, groupHeight)
    }

    if !current.items.isEmpty {
      rows.append(current)
    }
    return rows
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

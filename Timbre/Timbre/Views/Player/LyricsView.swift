import SwiftUI
import UniformTypeIdentifiers

private struct PlayerLyricsHighlightColorKey: EnvironmentKey {
    static let defaultValue: Color? = nil
}

extension EnvironmentValues {
    var playerLyricsHighlightColor: Color? {
        get { self[PlayerLyricsHighlightColorKey.self] }
        set { self[PlayerLyricsHighlightColorKey.self] = newValue }
    }
}

private struct LyricsInlineNavTitleModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
    }
}

struct LyricsView: View {
    /// Shown inside another page rather than as a sheet: no Done button.
    var embedded = false
    /// Shown as a full-bleed translucent blurred overlay inside `FullPlayerView`.
    var isOverlay = false
    /// Controls whether the lyrics options menu (`...`) is shown in the header/toolbar.
    var showsOptionsMenu = true
    /// What Done does; closes the sheet when nil.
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

    @State private var lyrics: Lyrics?
    @State private var source: LyricsSource?
    @State private var showImporter = false
    @State private var showCloudSearch = false
    @State private var importError: String?
    /// Bumped after an import, cloud confirm, or removal to reload.
    @State private var revision = 0

    private var loadKey: String { "\(player?.currentTrack?.id ?? "")#\(revision)" }

    private var effectiveHighlightColor: Color {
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
        .onReceive(NotificationCenter.default.publisher(for: .timbreLyricsDidChange)) { note in
            let changedID = note.object as? String
            if changedID == nil || changedID == player?.currentTrack?.id {
                revision += 1
            }
        }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: allowedImportContentTypes) { result in
            guard case .success(let url) = result, let id = player?.currentTrack?.id else { return }
            do {
                try store.importLyrics(from: url, trackID: id)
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
                CloudLyricsPickerSheet(track: track, canExportSidecar: canExport) { text, exportSidecar in
                    try store.saveImportedLyrics(text: text, trackID: track.id)
                    if exportSidecar, let audioURL {
                        try store.exportSidecarLyrics(text: text, for: audioURL)
                    }
                    NotificationCenter.default.post(name: .timbreLyricsDidChange, object: track.id)
                    revision += 1
                }
                .environment(\.languageManager, languageManager)
                .environment(\.locale, languageManager.effectiveLocale)
                .applyTheme(themeManager)
            }
        }
        .alert(L10n.tr("Lyrics Action Failed"),
               isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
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

    @ViewBuilder
    private var lyricsBodyContent: some View {
        Group {
            if let lyrics {
                if lyrics.isTimed { timed(lyrics) } else { plain(lyrics) }
            } else {
                ContentUnavailableView {
                    Label(L10n.tr("No Lyrics"), systemImage: "quote.bubble")
                } description: {
                    Text(L10n.tr("Import a .lrc, .ttml, or .txt file for this song, or put one with the same name next to it."))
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
            }
        }
        .background(Color.clear)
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
        guard let player, let library, let track = player.currentTrack else {
            lyrics = nil
            source = nil
            return
        }
        let embedded = await library.embeddedLyrics(for: track)
        guard track.id == player.currentTrack?.id else { return }
        let found = store.lyrics(
            trackID: track.id,
            fileURL: library.url(for: track),
            embedded: embedded,
            trackTitle: track.title,
            trackArtist: track.artist
        )
        lyrics = found?.0
        source = found?.1
    }

    private var timedLyricBaseFontSize: CGFloat {
        switch themeManager.settings.lyricsFontSize {
        case .compact: return 17
        case .medium: return 20
        case .large: return 24
        }
    }

    private var plainLyricBaseFontSize: CGFloat {
        switch themeManager.settings.lyricsFontSize {
        case .compact: return 15
        case .medium: return 17
        case .large: return 20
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
        TimedLyricsScrollView(
            lyrics: lyrics,
            currentTime: player?.currentTime ?? 0,
            fontSize: timedLyricBaseFontSize,
            horizontalAlignment: lyricHorizontalAlignment,
            frameAlignment: lyricFrameAlignment,
            textAlignment: lyricTextAlignment,
            scaleAnchor: lyricScaleAnchor,
            accentColor: effectiveHighlightColor,
            reduceMotion: reduceMotion,
            onSeek: { time in
                player?.seek(to: time)
            }
        )
    }

    private func plain(_ lyrics: Lyrics) -> some View {
        ScrollView {
            VStack(alignment: lyricHorizontalAlignment, spacing: 10) {
                ForEach(lyrics.lines) { line in
                    VStack(alignment: lyricHorizontalAlignment, spacing: 3) {
                        Text(line.text)
                            .font(.system(size: plainLyricBaseFontSize))
                        if let translation = line.translation, !translation.isEmpty {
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
           let exportPayload = currentExportableLyrics(for: track.id) {
            Button(L10n.tr("Save lyrics to song folder"), systemImage: "square.and.arrow.down") {
                do {
                    try store.exportSidecarLyrics(text: exportPayload.text, for: fileURL, format: exportPayload.format)
                    toastManager.show(L10n.tr("Saved lyrics to song folder."), systemImage: "checkmark.circle.fill")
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

    private func currentExportableLyrics(for trackID: String) -> (text: String, format: LyricsFormat)? {
        if let raw = store.rawImportedText(trackID: trackID) {
            let fmt = store.importedFormat(trackID: trackID) ?? LyricsDocumentParser.detectFormat(text: raw)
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
    let fontSize: CGFloat
    let horizontalAlignment: HorizontalAlignment
    let frameAlignment: Alignment
    let textAlignment: TextAlignment
    let scaleAnchor: UnitPoint
    let accentColor: Color
    let reduceMotion: Bool
    let onSeek: (TimeInterval) -> Void

    @State private var isManualScrolling = false
    @State private var scrollGraceTask: Task<Void, Never>?

    private var activeIndex: Int? {
        guard let matchedIndex = lyrics.lineIndex(at: currentTime),
              lyrics.lines.indices.contains(matchedIndex) else {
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
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) {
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

    @ViewBuilder
    private func scrollContent(proxy: ScrollViewProxy) -> some View {
        let baseScroll = ScrollView {
            LazyVStack(alignment: horizontalAlignment, spacing: 18) {
                ForEach(Array(lyrics.lines.enumerated()), id: \.element.id) { index, line in
                    let isCurrent = activeIndex == index
                    let anchorIndex = activeIndex ?? index
                    let distance = abs(index - anchorIndex)
                    let lineOpacity: Double = {
                        if isCurrent { return 1.0 }
                        if distance <= 1 { return 0.56 }
                        if distance <= 3 { return 0.36 }
                        return 0.22
                    }()
                    let lineScale: CGFloat = reduceMotion ? 1.0 : (isCurrent ? 1.02 : (distance <= 1 ? 0.96 : 0.92))

                    VStack(alignment: horizontalAlignment, spacing: 4) {
                        lyricTextView(for: line, isCurrent: isCurrent)
                            .font(.system(size: fontSize, weight: isCurrent ? .bold : .medium))
                        if let translation = line.translation, !translation.isEmpty {
                            Text(translation)
                                .font(.system(size: max(13, fontSize * 0.76), weight: isCurrent ? .medium : .regular))
                                .foregroundStyle(isCurrent ? accentColor.opacity(0.85) : Color.secondary.opacity(0.85))
                        }
                    }
                    .animation(nil, value: isCurrent)
                    .opacity(lineOpacity)
                    .scaleEffect(lineScale, anchor: scaleAnchor)
                    .multilineTextAlignment(textAlignment)
                    .frame(maxWidth: .infinity, alignment: frameAlignment)
                    .contentShape(Rectangle())
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: activeIndex)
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
                    .init(color: .clear, location: 1.0)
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
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) {
                    proxy.scrollTo(targetID, anchor: .center)
                }
            }
        }
    }
}

private extension View {
    @ViewBuilder
    func applySyncLyricsCircleGlass(accentColor: Color) -> some View {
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

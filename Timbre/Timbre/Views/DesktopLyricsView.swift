import SwiftUI

struct DesktopLyricsView: View {
  @Bindable var settings: DesktopLyricsSettings
  let onToggleLock: () -> Void
  let onClose: () -> Void

  @Environment(PlayerController.self) private var player
  @Environment(LibraryStore.self) private var library
  @Environment(\.lyricsStore) private var store
  @Environment(\.themeManager) private var themeManager

  @State private var lyricsPreferences = LyricsPreferencesStore()
  @State private var lyrics: Lyrics?
  @State private var revision = 0
  @State private var isHovering = false
  @State private var autoSearchedTrackIDs: Set<String> = []
  @State private var autoSearchTask: Task<Void, Never>?

  private var showControls: Bool {
    settings.isLocked ? settings.isHoveringWhenLocked : isHovering
  }

  private var activeIndex: Int? {
    guard let lyrics, lyrics.isTimed else { return nil }
    guard let matchedIndex = lyrics.lineIndex(at: player.currentTime),
      lyrics.lines.indices.contains(matchedIndex)
    else {
      return nil
    }
    if let targetTime = lyrics.lines[matchedIndex].time {
      return lyrics.lines.firstIndex(where: { line in
        guard let lineTime = line.time else { return false }
        return abs(lineTime - targetTime) < 0.02
      }) ?? matchedIndex
    }
    return matchedIndex
  }

  private var currentLine: LyricLine? {
    guard let lyrics else { return nil }
    if let idx = activeIndex, lyrics.lines.indices.contains(idx) {
      return lyrics.lines[idx]
    }
    return lyrics.lines.first
  }

  private var nextLineStart: TimeInterval? {
    guard let lyrics, let idx = activeIndex, idx + 1 < lyrics.lines.count else {
      return nil
    }
    return lyrics.lines[idx + 1].time
  }

  private var currentLineText: String {
    guard let track = player.currentTrack else { return "" }
    guard let currentLine else { return track.title }
    if !currentLine.text.isEmpty {
      return currentLine.text
    }
    if !currentLine.syllables.isEmpty {
      return currentLine.syllables.map(\.text).joined()
    }
    return ""
  }

  private var currentSyllables: [LyricSyllable] {
    guard activeIndex != nil else { return [] }
    return currentLine?.syllables ?? []
  }

  private var nextLineText: String? {
    guard settings.showTranslation, let lyrics else { return nil }
    if let translation = currentLine?.translation?.trimmingCharacters(in: .whitespacesAndNewlines),
      !translation.isEmpty
    {
      return translation
    }
    guard let idx = activeIndex, idx + 1 < lyrics.lines.count else {
      return nil
    }
    let text = lyrics.lines[idx + 1].text.trimmingCharacters(in: .whitespacesAndNewlines)
    return text.isEmpty ? nil : text
  }

  private var lyricAnimationKey: String {
    "\(activeIndex ?? -1)#\(currentLineText)#\(nextLineText ?? "")"
  }

  private var controlsBar: some View {
    HStack(spacing: 8) {
      Button(action: onToggleLock) {
        Label(
          L10n.tr(settings.isLocked ? "Unlock" : "Lock"),
          systemImage: settings.isLocked ? "lock.fill" : "lock.open"
        )
        .labelStyle(.iconOnly)
      }
      if !settings.isLocked {
        Button(action: onClose) {
          Label(L10n.tr("Hide"), systemImage: "xmark")
            .labelStyle(.iconOnly)
        }
      }
    }
    .buttonStyle(.plain)
    .foregroundStyle(.white)
    .font(.caption.weight(.semibold))
    .padding(.horizontal, 10)
    .padding(.vertical, 5)
    .background(.black.opacity(0.55), in: Capsule())
    .frame(height: 28)
    .opacity(showControls ? 1 : 0)
    .allowsHitTesting(showControls)
    .animation(.easeOut(duration: 0.14), value: showControls)
  }

  private var lyricsStack: some View {
    Group {
      switch settings.animation {
      case .dualFlip:
        DualFlipLyricsSlots(
          primaryText: currentLineText.isEmpty ? "♪" : currentLineText,
          syllables: currentSyllables,
          currentTime: player.currentTime,
          nextLineStart: nextLineStart,
          lineEndTime: currentLine?.endTime,
          isPlaying: player.isPlaying,
          secondaryText: nextLineText,
          lineKey: lyricAnimationKey,
          fontSize: settings.fontSize,
          accentColor: themeManager.accentColor,
          alignment: settings.alignment
        )

      case .dualFade:
        DualFadeLyricsView(
          primaryText: currentLineText.isEmpty ? "♪" : currentLineText,
          syllables: currentSyllables,
          currentTime: player.currentTime,
          nextLineStart: nextLineStart,
          lineEndTime: currentLine?.endTime,
          isPlaying: player.isPlaying,
          secondaryText: nextLineText,
          lineKey: lyricAnimationKey,
          fontSize: settings.fontSize,
          accentColor: themeManager.accentColor,
          alignment: settings.alignment
        )

      case .dualSlideUp:
        DualSlideUpRollLyricsView(
          primaryText: currentLineText.isEmpty ? "♪" : currentLineText,
          syllables: currentSyllables,
          currentTime: player.currentTime,
          nextLineStart: nextLineStart,
          lineEndTime: currentLine?.endTime,
          isPlaying: player.isPlaying,
          secondaryText: nextLineText,
          lineKey: lyricAnimationKey,
          fontSize: settings.fontSize,
          accentColor: themeManager.accentColor,
          alignment: settings.alignment
        )

      default:
        VStack(alignment: settings.alignment.horizontalAlignment, spacing: 4) {
          AnimatedLyricLine(animation: settings.animation, key: lyricAnimationKey) {
            DesktopPrimaryLyricText(
              text: currentLineText.isEmpty ? "♪" : currentLineText,
              syllables: currentSyllables,
              currentTime: player.currentTime,
              nextLineStart: nextLineStart,
              lineEndTime: currentLine?.endTime,
              isPlaying: player.isPlaying,
              fontSize: settings.fontSize,
              accentColor: themeManager.accentColor,
              alignment: settings.alignment
            )
          }
          if let nextLineText {
            secondaryLineView(nextLineText)
          }
        }
      }
    }
  }

  private func secondaryLineView(_ text: String) -> some View {
    Text(text)
      .font(.system(size: max(13, settings.fontSize * 0.62), weight: .medium))
      .foregroundStyle(.white.opacity(0.88))
      .shadow(color: .black.opacity(0.75), radius: 3, y: 1)
      .lineLimit(2)
      .fixedSize(horizontal: false, vertical: true)
      .multilineTextAlignment(settings.alignment.textAlignment)
      .frame(maxWidth: .infinity, alignment: settings.alignment.frameAlignment)
  }

  var body: some View {
    VStack(alignment: settings.alignment.horizontalAlignment, spacing: 6) {
      if settings.isNearTop {
        lyricsStack
        controlsBar
      } else {
        controlsBar
        lyricsStack
      }
    }
    .padding(.horizontal, 20)
    .padding(.vertical, 10)
    .frame(width: settings.panelWidth, alignment: settings.alignment.frameAlignment)
    .contentShape(Rectangle())
    .onHover { hovering in
      isHovering = hovering
    }
    .task(id: "\(player.currentTrack?.id ?? "")#\(revision)") {
      await reloadLyrics()
    }
    .onDisappear {
      autoSearchTask?.cancel()
    }
    .onReceive(NotificationCenter.default.publisher(for: .timbreLyricsDidChange)) { note in
      let changedID = note.object as? String
      if changedID == nil || changedID == player.currentTrack?.id {
        if let changedID {
          autoSearchedTrackIDs.remove(changedID)
        } else {
          autoSearchedTrackIDs.removeAll()
          lyricsPreferences.reload()
        }
        revision += 1
      }
    }
  }

  private func reloadLyrics() async {
    autoSearchTask?.cancel()

    guard let track = player.currentTrack else {
      lyrics = nil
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
        return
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
    lyrics =
      store.lyrics(
        trackID: track.id,
        fileURL: library.url(for: track),
        embedded: embedded,
        trackTitle: track.title,
        trackArtist: track.artist,
        allowLocalSources: allowLocal
      )?.0
  }
}

private struct DesktopPrimaryLyricText: View {
  let text: String
  let syllables: [LyricSyllable]
  let currentTime: TimeInterval
  let nextLineStart: TimeInterval?
  let lineEndTime: TimeInterval?
  let isPlaying: Bool
  let fontSize: CGFloat
  let accentColor: Color
  let alignment: DesktopLyricsAlignment

  var body: some View {
    if syllables.isEmpty || text == "♪" {
      Text(text)
        .font(.system(size: fontSize, weight: .bold))
        .foregroundStyle(accentColor)
        .shadow(color: .black.opacity(0.8), radius: 5, y: 1)
        .fixedSize(horizontal: false, vertical: true)
        .multilineTextAlignment(alignment.textAlignment)
        .frame(maxWidth: .infinity, alignment: alignment.frameAlignment)
    } else {
      DesktopSmoothSyllableCanvasView(
        text: text,
        syllables: syllables,
        targetTime: currentTime,
        nextLineStart: nextLineStart,
        lineEndTime: lineEndTime,
        isPlaying: isPlaying,
        fontSize: fontSize,
        accentColor: accentColor,
        alignment: alignment
      )
    }
  }
}

private struct DesktopSmoothSyllableCanvasView: View {
  let text: String
  let syllables: [LyricSyllable]
  let targetTime: TimeInterval
  let nextLineStart: TimeInterval?
  let lineEndTime: TimeInterval?
  let isPlaying: Bool
  let fontSize: CGFloat
  let accentColor: Color
  let alignment: DesktopLyricsAlignment

  @State private var displayTime: TimeInterval = 0
  @State private var lastAnchorDate: Date?

  var body: some View {
    TimelineView(.animation(paused: !isPlaying)) { context in
      let effectiveTime = computeEffectiveTime(now: context.date)
      DesktopSyllableCanvasLineView(
        text: text,
        syllables: syllables,
        currentTime: effectiveTime,
        nextLineStart: nextLineStart,
        lineEndTime: lineEndTime,
        fontSize: fontSize,
        accentColor: accentColor,
        alignment: alignment
      )
    }
    .onAppear {
      displayTime = targetTime
      lastAnchorDate = Date()
    }
    .onChange(of: text) { _, _ in
      displayTime = targetTime
      lastAnchorDate = nil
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

  private func computeEffectiveTime(now: Date) -> TimeInterval {
    guard isPlaying else { return targetTime }
    let base = max(displayTime, targetTime)
    guard let anchor = lastAnchorDate else { return base }
    let dt = max(0, min(now.timeIntervalSince(anchor), 0.16))
    let extrapolated = base + dt
    let upperBound: TimeInterval = {
      if let nextStart = nextLineStart, nextStart > targetTime {
        return min(nextStart, targetTime + 0.65)
      }
      if let end = lineEndTime, end > targetTime {
        return min(end, targetTime + 0.65)
      }
      return targetTime + 0.45
    }()
    return min(extrapolated, upperBound)
  }
}

private struct DesktopSyllableCanvasLineView: View {
  let text: String
  let syllables: [LyricSyllable]
  let currentTime: TimeInterval
  let nextLineStart: TimeInterval?
  let lineEndTime: TimeInterval?
  let fontSize: CGFloat
  let accentColor: Color
  let alignment: DesktopLyricsAlignment

  @State private var measuredHeight: CGFloat = 0

  @AppStorage(SyllableAnimationStyle.storageKey) private var syllableStyleRaw =
    SyllableAnimationStyle.standard.rawValue
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let resolvedAccent = resolvedDisplayColor(accentColor)
    let font = Font.system(size: fontSize, weight: .bold)
    let baseColor = Color.white.opacity(0.62)
    let activeColor = resolvedAccent
    let targetHeight = measuredHeight > 0 ? measuredHeight : ceil(fontSize * 1.32)
    let style = SyllableAnimationStyle(rawValue: syllableStyleRaw) ?? .standard
    let isBouncing = style == .bouncingNotes

    Canvas { context, size in
      guard !syllables.isEmpty else { return }
      let usableWidth = max(40, size.width - 4)

      struct PlacedToken {
        let index: Int
        let text: String
        let rect: CGRect
        let progress: Double
      }

      var placed: [PlacedToken] = []
      var rowTokens: [(index: Int, text: String, size: CGSize, progress: Double)] = []
      var rowWidth: CGFloat = 0
      let lineSpacing: CGFloat = isBouncing ? 7 : 4

      for (idx, syl) in syllables.enumerated() {
        let resolved = context.resolve(Text(syl.text).font(font))
        let tokSize = resolved.measure(
          in: CGSize(width: usableWidth, height: .greatestFiniteMagnitude))
        let progress = syllableProgress(at: idx, in: syllables, smooth: isBouncing)

        if !rowTokens.isEmpty && (rowWidth + tokSize.width) > usableWidth {
          appendRow(rowTokens, width: rowWidth)
          rowTokens = [(idx, syl.text, tokSize, progress)]
          rowWidth = tokSize.width
        } else {
          rowTokens.append((idx, syl.text, tokSize, progress))
          rowWidth += tokSize.width
        }
      }
      if !rowTokens.isEmpty {
        appendRow(rowTokens, width: rowWidth)
      }

      let totalHeight = (placed.last?.rect.maxY ?? (fontSize * 1.25)) + 2
      if abs(totalHeight - measuredHeight) > 0.5 {
        DispatchQueue.main.async {
          if abs(totalHeight - measuredHeight) > 0.5 {
            measuredHeight = ceil(totalHeight)
          }
        }
      }

      func appendRow(
        _ tokens: [(index: Int, text: String, size: CGSize, progress: Double)], width: CGFloat
      ) {
        let yTop = placed.last?.rect.maxY ?? 0
        let y = (placed.isEmpty ? 2 : yTop + lineSpacing)
        let rowHeight = tokens.map(\.size.height).max() ?? fontSize
        var x: CGFloat = {
          switch alignment {
          case .center:
            return max(0, (size.width - width) / 2)
          case .trailing:
            return max(0, size.width - width)
          default:
            return 0
          }
        }()
        for t in tokens {
          let rect = CGRect(
            x: x, y: y + (rowHeight - t.size.height) / 2, width: t.size.width, height: t.size.height
          )
          placed.append(PlacedToken(index: t.index, text: t.text, rect: rect, progress: t.progress))
          x += t.size.width
        }
      }

      for token in placed {
        let clampedP = min(max(token.progress, 0), 1)
        let isActiveSyllable = clampedP > 0.001 && clampedP < 0.999
        let liftY: CGFloat = (isBouncing && !reduceMotion) ? (-2.4 * sin(clampedP * .pi)) : 0
        let drawCenter = CGPoint(x: token.rect.midX, y: token.rect.midY + liftY)

        let resolvedBase = context.resolve(Text(token.text).font(font).foregroundColor(baseColor))
        context.draw(resolvedBase, at: drawCenter, anchor: .center)

        if isBouncing && !reduceMotion && isActiveSyllable {
          var bounceCtx = context
          bounceCtx.addFilter(
            .shadow(
              color: resolvedAccent.opacity(0.32 * sin(clampedP * .pi)), radius: 6, x: 0, y: 0))
          let bounceText = bounceCtx.resolve(
            Text(token.text).font(font).foregroundColor(resolvedAccent))
          bounceCtx.draw(bounceText, at: drawCenter, anchor: .center)
        }

        if clampedP > 0 {
          let fillWidth = token.rect.width * clampedP
          let tailPad: CGFloat = clampedP >= 0.999 ? 2.0 : 0.75
          let clipRect = CGRect(
            x: token.rect.minX - 1.0,
            y: token.rect.minY + liftY - 3,
            width: max(0, fillWidth + tailPad),
            height: token.rect.height + 6
          )
          var activeCtx = context
          activeCtx.clip(to: Path(clipRect))
          let resolvedActive = context.resolve(
            Text(token.text).font(font).foregroundColor(activeColor))
          activeCtx.draw(resolvedActive, at: drawCenter, anchor: .center)
        }
      }
    }
    .shadow(color: .black.opacity(0.8), radius: 5, y: 1)
    .frame(maxWidth: .infinity)
    .frame(height: targetHeight)
    .onChange(of: text) { _, _ in
      measuredHeight = 0
    }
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

  private func syllableProgress(at index: Int, in syllables: [LyricSyllable], smooth: Bool = false)
    -> Double
  {
    let syl = syllables[index]
    let start = syl.start
    let nextStart = index + 1 < syllables.count ? syllables[index + 1].start : nil
    if let nextStart, currentTime >= nextStart {
      return 1
    }
    let fallbackEnd = nextStart ?? nextLineStart ?? lineEndTime ?? (start + 0.55)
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

private struct DualFlipLyricsSlots: View {
  let primaryText: String
  let syllables: [LyricSyllable]
  let currentTime: TimeInterval
  let nextLineStart: TimeInterval?
  let lineEndTime: TimeInterval?
  let isPlaying: Bool
  let secondaryText: String?
  let lineKey: String
  let fontSize: CGFloat
  let accentColor: Color
  let alignment: DesktopLyricsAlignment

  @State private var primaryAngle: Double = 0
  @State private var primaryOpacity: Double = 1
  @State private var secondaryAngle: Double = 0
  @State private var secondaryOpacity: Double = 0.88

  var body: some View {
    VStack(alignment: alignment.horizontalAlignment, spacing: 6) {
      DesktopPrimaryLyricText(
        text: primaryText,
        syllables: syllables,
        currentTime: currentTime,
        nextLineStart: nextLineStart,
        lineEndTime: lineEndTime,
        isPlaying: isPlaying,
        fontSize: fontSize,
        accentColor: accentColor,
        alignment: alignment
      )
      .opacity(primaryOpacity)
      .rotation3DEffect(
        .degrees(primaryAngle),
        axis: (x: 1, y: 0, z: 0),
        anchor: .center,
        perspective: 0.65
      )

      if let secondaryText {
        Text(secondaryText)
          .font(.system(size: max(13, fontSize * 0.62), weight: .medium))
          .foregroundStyle(.white.opacity(0.88))
          .shadow(color: .black.opacity(0.75), radius: 3, y: 1)
          .lineLimit(2)
          .fixedSize(horizontal: false, vertical: true)
          .multilineTextAlignment(alignment.textAlignment)
          .frame(maxWidth: .infinity, alignment: alignment.frameAlignment)
          .opacity(secondaryOpacity)
          .rotation3DEffect(
            .degrees(secondaryAngle),
            axis: (x: 1, y: 0, z: 0),
            anchor: .top,
            perspective: 0.65
          )
      }
    }
    .task(id: lineKey) {
      primaryAngle = -68
      primaryOpacity = 0.15
      secondaryAngle = 55
      secondaryOpacity = 0.25

      withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
        primaryAngle = 0
        primaryOpacity = 1
      }
      withAnimation(.easeOut(duration: 0.28).delay(0.05)) {
        secondaryAngle = 0
        secondaryOpacity = 0.88
      }
    }
  }
}

private struct DualFadeLyricsView: View {
  let primaryText: String
  let syllables: [LyricSyllable]
  let currentTime: TimeInterval
  let nextLineStart: TimeInterval?
  let lineEndTime: TimeInterval?
  let isPlaying: Bool
  let secondaryText: String?
  let lineKey: String
  let fontSize: CGFloat
  let accentColor: Color
  let alignment: DesktopLyricsAlignment

  @State private var currentPrimary: String = ""
  @State private var currentSecondary: String?
  @State private var outgoingPrimary: String?
  @State private var outgoingSecondary: String?

  @State private var incomingOpacity: Double = 1
  @State private var outgoingOpacity: Double = 0
  @State private var isInitialized = false

  private var secondaryFontSize: CGFloat {
    max(13, fontSize * 0.62)
  }

  var body: some View {
    ZStack(alignment: alignment.frameAlignment) {
      if outgoingPrimary != nil || outgoingSecondary != nil {
        VStack(alignment: alignment.horizontalAlignment, spacing: 4) {
          if let outgoingPrimary {
            Text(outgoingPrimary)
              .font(.system(size: fontSize, weight: .bold))
              .foregroundStyle(accentColor)
              .shadow(color: .black.opacity(0.8), radius: 5, y: 1)
              .fixedSize(horizontal: false, vertical: true)
              .multilineTextAlignment(alignment.textAlignment)
              .frame(maxWidth: .infinity, alignment: alignment.frameAlignment)
          }
          if let outgoingSecondary {
            Text(outgoingSecondary)
              .font(.system(size: secondaryFontSize, weight: .medium))
              .foregroundStyle(.white.opacity(0.88))
              .shadow(color: .black.opacity(0.75), radius: 3, y: 1)
              .lineLimit(2)
              .fixedSize(horizontal: false, vertical: true)
              .multilineTextAlignment(alignment.textAlignment)
              .frame(maxWidth: .infinity, alignment: alignment.frameAlignment)
          }
        }
        .opacity(outgoingOpacity)
        .allowsHitTesting(false)
      }

      VStack(alignment: alignment.horizontalAlignment, spacing: 4) {
        DesktopPrimaryLyricText(
          text: currentPrimary.isEmpty ? "♪" : currentPrimary,
          syllables: syllables,
          currentTime: currentTime,
          nextLineStart: nextLineStart,
          lineEndTime: lineEndTime,
          isPlaying: isPlaying,
          fontSize: fontSize,
          accentColor: accentColor,
          alignment: alignment
        )

        if let currentSecondary {
          Text(currentSecondary)
            .font(.system(size: secondaryFontSize, weight: .medium))
            .foregroundStyle(.white.opacity(0.88))
            .shadow(color: .black.opacity(0.75), radius: 3, y: 1)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(alignment.textAlignment)
            .frame(maxWidth: .infinity, alignment: alignment.frameAlignment)
        }
      }
      .opacity(incomingOpacity)
    }
    .task(id: lineKey) {
      if !isInitialized {
        isInitialized = true
        currentPrimary = primaryText
        currentSecondary = secondaryText
        incomingOpacity = 1
        outgoingOpacity = 0
        return
      }

      outgoingPrimary = currentPrimary.isEmpty ? nil : currentPrimary
      outgoingSecondary = currentSecondary
      outgoingOpacity = 1

      currentPrimary = primaryText
      currentSecondary = secondaryText
      incomingOpacity = 0.08

      withAnimation(.easeInOut(duration: 0.42)) {
        outgoingOpacity = 0
        incomingOpacity = 1
      }

      try? await Task.sleep(for: .milliseconds(450))
      guard !Task.isCancelled else { return }
      outgoingPrimary = nil
      outgoingSecondary = nil
    }
  }
}

private struct AnimatedLyricLine<Content: View>: View {
  let animation: DesktopLyricsAnimation
  let key: String
  @ViewBuilder let content: () -> Content

  @State private var blurRadius: CGFloat = 0
  @State private var scale: CGFloat = 1
  @State private var offsetY: CGFloat = 0
  @State private var opacity: Double = 1

  var body: some View {
    content()
      .opacity(opacity)
      .scaleEffect(scale)
      .offset(y: offsetY)
      .blur(radius: blurRadius)
      .id(key)
      .task(id: key) {
        playEnterAnimation()
      }
  }

  private func playEnterAnimation() {
    switch animation {
    case .none, .dualFlip, .dualFade, .dualSlideUp:
      opacity = 1
      scale = 1
      offsetY = 0
      blurRadius = 0

    case .fade:
      opacity = 0.15
      scale = 1
      offsetY = 0
      blurRadius = 0
      withAnimation(.easeOut(duration: 0.22)) {
        opacity = 1
      }

    case .slideUp:
      opacity = 0
      scale = 1
      offsetY = 10
      blurRadius = 0
      withAnimation(.easeOut(duration: 0.24)) {
        opacity = 1
        offsetY = 0
      }

    case .pop:
      opacity = 0
      scale = 0.94
      offsetY = 4
      blurRadius = 0
      withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
        opacity = 1
        scale = 1
        offsetY = 0
      }

    case .softFocus:
      opacity = 0.2
      scale = 1
      offsetY = 0
      blurRadius = 6
      withAnimation(.easeOut(duration: 0.28)) {
        opacity = 1
        blurRadius = 0
      }
    }
  }
}

private struct DualSlideUpRollLyricsView: View {
  let primaryText: String
  let syllables: [LyricSyllable]
  let currentTime: TimeInterval
  let nextLineStart: TimeInterval?
  let lineEndTime: TimeInterval?
  let isPlaying: Bool
  let secondaryText: String?
  let lineKey: String
  let fontSize: CGFloat
  let accentColor: Color
  let alignment: DesktopLyricsAlignment

  @State private var displayedPrimary: String = ""
  @State private var displayedSecondary: String?
  @State private var outgoingPrimary: String?

  @State private var rollProgress: CGFloat = 1
  @State private var isInitialized = false

  private var secondaryFontSize: CGFloat {
    max(13, fontSize * 0.62)
  }

  var body: some View {
    ZStack(alignment: alignment.frameAlignment) {
      if let outgoingPrimary {
        Text(outgoingPrimary)
          .font(.system(size: fontSize, weight: .bold))
          .foregroundStyle(accentColor)
          .shadow(color: .black.opacity(0.8), radius: 5, y: 1)
          .fixedSize(horizontal: false, vertical: true)
          .multilineTextAlignment(alignment.textAlignment)
          .frame(maxWidth: .infinity, alignment: alignment.frameAlignment)
          .offset(y: -26 * rollProgress)
          .rotation3DEffect(
            .degrees(42 * rollProgress),
            axis: (x: 1, y: 0, z: 0),
            anchor: .top,
            perspective: 0.65
          )
          .opacity(Double(1 - rollProgress))
      }

      VStack(alignment: alignment.horizontalAlignment, spacing: 4) {
        DesktopPrimaryLyricText(
          text: displayedPrimary.isEmpty ? "♪" : displayedPrimary,
          syllables: syllables,
          currentTime: currentTime,
          nextLineStart: nextLineStart,
          lineEndTime: lineEndTime,
          isPlaying: isPlaying,
          fontSize: fontSize,
          accentColor: accentColor,
          alignment: alignment
        )
        .offset(y: (1 - rollProgress) * 24)
        .rotation3DEffect(
          .degrees((1 - rollProgress) * -32),
          axis: (x: 1, y: 0, z: 0),
          anchor: .bottom,
          perspective: 0.65
        )
        .opacity(0.45 + 0.55 * Double(rollProgress))

        if let displayedSecondary {
          Text(displayedSecondary)
            .font(.system(size: secondaryFontSize, weight: .medium))
            .foregroundStyle(.white.opacity(0.88))
            .shadow(color: .black.opacity(0.75), radius: 3, y: 1)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(alignment.textAlignment)
            .frame(maxWidth: .infinity, alignment: alignment.frameAlignment)
            .offset(y: (1 - rollProgress) * 16)
            .rotation3DEffect(
              .degrees((1 - rollProgress) * 38),
              axis: (x: 1, y: 0, z: 0),
              anchor: .top,
              perspective: 0.65
            )
            .opacity(Double(rollProgress) * 0.88)
        }
      }
    }
    .task(id: lineKey) {
      if !isInitialized {
        isInitialized = true
        displayedPrimary = primaryText
        displayedSecondary = secondaryText
        rollProgress = 1
        return
      }

      outgoingPrimary = displayedPrimary.isEmpty ? nil : displayedPrimary
      displayedPrimary = primaryText
      displayedSecondary = secondaryText

      rollProgress = 0
      withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
        rollProgress = 1
      }

      try? await Task.sleep(for: .milliseconds(380))
      guard !Task.isCancelled else { return }
      outgoingPrimary = nil
    }
  }
}

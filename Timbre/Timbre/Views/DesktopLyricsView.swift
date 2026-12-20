import SwiftUI

struct DesktopLyricsView: View {
    @Bindable var settings: DesktopLyricsSettings
    let onToggleLock: () -> Void
    let onClose: () -> Void

    @Environment(PlayerController.self) private var player
    @Environment(LibraryStore.self) private var library
    @Environment(\.lyricsStore) private var store
    @Environment(\.themeManager) private var themeManager

    @State private var lyrics: Lyrics?
    @State private var revision = 0
    @State private var isHovering = false

    private var showControls: Bool {
        settings.isLocked ? settings.isHoveringWhenLocked : isHovering
    }

    private var activeIndex: Int? {
        guard let lyrics, lyrics.isTimed else { return nil }
        guard let matchedIndex = lyrics.lineIndex(at: player.currentTime),
              lyrics.lines.indices.contains(matchedIndex) else {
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
           !translation.isEmpty {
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
        .onReceive(NotificationCenter.default.publisher(for: .timbreLyricsDidChange)) { note in
            let changedID = note.object as? String
            if changedID == nil || changedID == player.currentTrack?.id {
                revision += 1
            }
        }
    }

    private func reloadLyrics() async {
        guard let track = player.currentTrack else {
            lyrics = nil
            return
        }
        let embedded = await library.embeddedLyrics(for: track)
        guard track.id == player.currentTrack?.id else { return }
        lyrics = store.lyrics(
            trackID: track.id,
            fileURL: library.url(for: track),
            embedded: embedded,
            trackTitle: track.title,
            trackArtist: track.artist
        )?.0
    }
}

private struct DesktopPrimaryLyricText: View {
    let text: String
    let syllables: [LyricSyllable]
    let currentTime: TimeInterval
    let fontSize: CGFloat
    let accentColor: Color
    let alignment: DesktopLyricsAlignment

    private var renderedText: Text {
        guard !syllables.isEmpty, text != "♪" else {
            return Text(text).foregroundStyle(accentColor)
        }
        return syllables.reduce(Text("")) { partial, syllable in
            let sung = currentTime >= syllable.start
            let piece = Text(syllable.text)
                .foregroundStyle(sung ? accentColor : Color.white.opacity(0.62))
            return partial + piece
        }
    }

    var body: some View {
        renderedText
            .font(.system(size: fontSize, weight: .bold))
            .shadow(color: .black.opacity(0.8), radius: 5, y: 1)
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(alignment.textAlignment)
            .frame(maxWidth: .infinity, alignment: alignment.frameAlignment)
    }
}

private struct DualFlipLyricsSlots: View {
    let primaryText: String
    let syllables: [LyricSyllable]
    let currentTime: TimeInterval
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

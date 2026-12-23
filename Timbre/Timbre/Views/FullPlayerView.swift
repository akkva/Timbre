import AppKit
import CoreImage
import SwiftUI
import UniformTypeIdentifiers

private struct PlayerLyricsSecondaryColorKey: EnvironmentKey {
  static let defaultValue: Color = Color(red: 0.80, green: 0.79, blue: 0.82).opacity(0.62)
}

extension EnvironmentValues {
  var playerLyricsSecondaryColor: Color {
    get { self[PlayerLyricsSecondaryColorKey.self] }
    set { self[PlayerLyricsSecondaryColorKey.self] = newValue }
  }
}

struct PlayerExtractedPalette: Equatable {
  var primary: Color
  var secondary: Color
  var accent: Color
  var titleTint: Color
  var subtitleTint: Color

  static let fallback = PlayerExtractedPalette(
    primary: Color(red: 0.22, green: 0.14, blue: 0.24),
    secondary: Color(red: 0.10, green: 0.08, blue: 0.14),
    accent: Color(red: 0.72, green: 0.34, blue: 0.56),
    titleTint: Color(red: 0.88, green: 0.86, blue: 0.89),
    subtitleTint: Color(red: 0.80, green: 0.79, blue: 0.82).opacity(0.86)
  )

  nonisolated static func extract(from nsImage: NSImage?) -> PlayerExtractedPalette {
    guard let nsImage else { return .fallback }

    let sampleSize = NSSize(width: 16, height: 16)
    let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil,
      pixelsWide: Int(sampleSize.width),
      pixelsHigh: Int(sampleSize.height),
      bitsPerSample: 8,
      samplesPerPixel: 4,
      hasAlpha: true,
      isPlanar: false,
      colorSpaceName: .deviceRGB,
      bytesPerRow: 0,
      bitsPerPixel: 0
    )

    guard let rep else { return .fallback }

    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current = ctx
    nsImage.draw(
      in: NSRect(origin: .zero, size: sampleSize),
      from: NSRect(origin: .zero, size: nsImage.size),
      operation: .copy,
      fraction: 1.0
    )
    NSGraphicsContext.restoreGraphicsState()

    var rSum: CGFloat = 0
    var gSum: CGFloat = 0
    var bSum: CGFloat = 0
    var count: CGFloat = 0

    var vividColor: NSColor?
    var maxSat: CGFloat = 0

    for y in 0..<Int(sampleSize.height) {
      for x in 0..<Int(sampleSize.width) {
        guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
        rSum += c.redComponent
        gSum += c.greenComponent
        bSum += c.blueComponent
        count += 1

        let sat = c.saturationComponent
        let bri = c.brightnessComponent
        if sat > maxSat && bri > 0.22 && bri < 0.95 {
          maxSat = sat
          vividColor = c
        }
      }
    }

    guard count > 0 else { return .fallback }

    let avgR = rSum / count
    let avgG = gSum / count
    let avgB = bSum / count

    let primary = Color(
      red: max(0.08, min(0.68, avgR * 0.52)),
      green: max(0.08, min(0.68, avgG * 0.52)),
      blue: max(0.08, min(0.68, avgB * 0.52))
    )

    let secondary = Color(
      red: max(0.05, min(0.52, avgR * 0.28)),
      green: max(0.05, min(0.52, avgG * 0.28)),
      blue: max(0.05, min(0.52, avgB * 0.28))
    )

    let baseVivid =
      vividColor
      ?? NSColor(
        red: max(0.3, avgR),
        green: max(0.3, avgG),
        blue: max(0.3, avgB),
        alpha: 1.0
      )

    let accent = Color(
      red: max(0.14, min(0.88, baseVivid.redComponent * 0.80)),
      green: max(0.14, min(0.88, baseVivid.greenComponent * 0.80)),
      blue: max(0.14, min(0.88, baseVivid.blueComponent * 0.80))
    )

    let titleR = min(1.0, baseVivid.redComponent * 0.16 + 0.84)
    let titleG = min(1.0, baseVivid.greenComponent * 0.16 + 0.84)
    let titleB = min(1.0, baseVivid.blueComponent * 0.16 + 0.84)
    let titleTint = Color(red: titleR, green: titleG, blue: titleB)

    let subtitleR = min(1.0, baseVivid.redComponent * 0.12 + 0.78)
    let subtitleG = min(1.0, baseVivid.greenComponent * 0.12 + 0.78)
    let subtitleB = min(1.0, baseVivid.blueComponent * 0.12 + 0.78)
    let subtitleTint = Color(red: subtitleR, green: subtitleG, blue: subtitleB).opacity(0.86)

    return PlayerExtractedPalette(
      primary: primary,
      secondary: secondary,
      accent: accent,
      titleTint: titleTint,
      subtitleTint: subtitleTint
    )
  }
}

private final class ExtractedPaletteBox: NSObject {
  let palette: PlayerExtractedPalette
  init(_ palette: PlayerExtractedPalette) {
    self.palette = palette
  }
}

enum PlayerPaletteCache {
  private static let lock = NSLock()

  private static let paletteCache: NSCache<NSString, ExtractedPaletteBox> = {
    let c = NSCache<NSString, ExtractedPaletteBox>()
    c.countLimit = 128
    return c
  }()

  private static let backdropImageCache: NSCache<NSString, NSImage> = {
    let c = NSCache<NSString, NSImage>()
    c.countLimit = 128
    return c
  }()

  private static let blurredBackdropCache: NSCache<NSString, NSImage> = {
    let c = NSCache<NSString, NSImage>()
    c.countLimit = 128
    return c
  }()

  nonisolated static func blurredBackdropImage(
    forKey key: String?, artwork: NSImage?, radius: CGFloat = 28
  ) -> NSImage? {
    guard let artwork else { return nil }
    if let key {
      lock.lock()
      let cached = blurredBackdropCache.object(forKey: key as NSString)
      lock.unlock()
      if let cached {
        return cached
      }
    }
    let small = downsampledImage(artwork, maxDimension: 96)
    let blurred = applyGaussianBlur(to: small, radius: radius) ?? small
    if let key {
      lock.lock()
      blurredBackdropCache.setObject(blurred, forKey: key as NSString)
      lock.unlock()
    }
    return blurred
  }

  nonisolated private static func applyGaussianBlur(to image: NSImage, radius: CGFloat) -> NSImage?
  {
    guard let tiff = image.tiffRepresentation,
      let ciImage = CIImage(data: tiff)
    else { return nil }
    let filter = CIFilter(name: "CIGaussianBlur")
    filter?.setValue(ciImage, forKey: kCIInputImageKey)
    filter?.setValue(radius, forKey: kCIInputRadiusKey)
    guard let output = filter?.outputImage else { return nil }
    let extent = ciImage.extent.insetBy(dx: -radius * 1.5, dy: -radius * 1.5)
    let cropped = output.cropped(to: extent)
    let ctx = CIContext(options: [.useSoftwareRenderer: false])
    guard let cgImage = ctx.createCGImage(cropped, from: extent) else { return nil }
    return NSImage(cgImage: cgImage, size: NSSize(width: extent.width, height: extent.height))
  }

  nonisolated static func palette(forKey key: String?, artwork: NSImage?) -> PlayerExtractedPalette
  {
    if let key {
      lock.lock()
      let cached = paletteCache.object(forKey: key as NSString)?.palette
      lock.unlock()
      if let cached {
        return cached
      }
    }
    let extracted = PlayerExtractedPalette.extract(from: artwork)
    if let key, artwork != nil {
      lock.lock()
      paletteCache.setObject(ExtractedPaletteBox(extracted), forKey: key as NSString)
      lock.unlock()
    }
    return extracted
  }

  nonisolated static func backdropImage(
    forKey key: String?, artwork: NSImage?, maxDimension: CGFloat = 64
  ) -> NSImage? {
    guard let artwork else { return nil }
    if let key {
      lock.lock()
      let cached = backdropImageCache.object(forKey: key as NSString)
      lock.unlock()
      if let cached {
        return cached
      }
    }
    let downsampled = downsampledImage(artwork, maxDimension: maxDimension)
    if let key {
      lock.lock()
      backdropImageCache.setObject(downsampled, forKey: key as NSString)
      lock.unlock()
    }
    return downsampled
  }

  nonisolated static func downsampledImage(_ source: NSImage, maxDimension: CGFloat = 64) -> NSImage
  {
    guard source.size.width > 0, source.size.height > 0 else { return source }
    let ratio = min(maxDimension / source.size.width, maxDimension / source.size.height, 1.0)
    let targetSize = NSSize(
      width: max(1, (source.size.width * ratio).rounded()),
      height: max(1, (source.size.height * ratio).rounded())
    )
    let target = NSImage(size: targetSize)
    target.lockFocus()
    NSGraphicsContext.current?.imageInterpolation = .low
    source.draw(
      in: NSRect(origin: .zero, size: targetSize),
      from: NSRect(origin: .zero, size: source.size),
      operation: .copy,
      fraction: 1.0
    )
    target.unlockFocus()
    return target
  }
}

struct FullPlayerView: View {
  var onClose: (() -> Void)? = nil

  enum SidePane: String, CaseIterable, Identifiable {
    case lyrics = "Lyrics"
    case queue = "Queue"
    var id: String { rawValue }

    @MainActor
    var localizedTitle: String { L10n.tr(rawValue) }
  }

  static let twoColumnWidth: CGFloat = 760

  @State private var showLyricsOverlay = false
  @AppStorage("playerSidePane") private var sidePane: SidePane = .lyrics
  @Environment(PlayerController.self) private var player: PlayerController?
  @Environment(LibraryStore.self) private var library: LibraryStore?
  @Environment(QueueStore.self) private var queues: QueueStore?
  @Environment(PlayHistoryStore.self) private var history: PlayHistoryStore?
  @Environment(\.appNavigation) private var navigation
  @Environment(\.lyricsStore) private var lyricsStore
  @Environment(\.languageManager) private var languageManager
  @Environment(\.themeManager) private var themeManager
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  @State private var showLyricsImporter = false
  @State private var showLyricsCloudSearch = false
  @State private var lyricsImportError: String?
  @State private var headerLyrics: Lyrics?
  @State private var headerLyricsSource: LyricsSource?
  @State private var lyricsHeaderRevision = 0
  @State private var titleAccentColor: Color
  @State private var subtitleAccentColor: Color

  private let initialArtwork: NSImage?
  private let initialPalette: PlayerExtractedPalette

  init(
    initialArtwork: NSImage? = nil,
    initialPalette: PlayerExtractedPalette? = nil,
    onClose: (() -> Void)? = nil
  ) {
    self.onClose = onClose
    self.initialArtwork = initialArtwork
    let palette = initialPalette ?? PlayerExtractedPalette.extract(from: initialArtwork)
    self.initialPalette = palette
    _titleAccentColor = State(initialValue: palette.titleTint)
    _subtitleAccentColor = State(initialValue: palette.subtitleTint)
  }

  var body: some View {
    GeometryReader { proxy in
      let twoColumn = proxy.size.width >= Self.twoColumnWidth
      ZStack {
        if twoColumn {
          HStack(spacing: 0) {
            PlayerPage(
              showsClose: true,
              activeSidePane: sidePane,
              isLyricsOverlayOpen: false,
              titleColor: titleAccentColor,
              subtitleColor: subtitleAccentColor,
              onSelectQueuePane: {
                withAnimation(TimbreMotion.viewSwitch(reduceMotion: reduceMotion)) {
                  sidePane = .queue
                }
              },
              onClose: onClose
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            CenteredFadingDivider()
            sideColumn
              .frame(maxWidth: .infinity, maxHeight: .infinity)
          }
        } else {
          PlayerPage(
            showsClose: onClose != nil,
            activeSidePane: nil,
            isLyricsOverlayOpen: showLyricsOverlay,
            titleColor: titleAccentColor,
            subtitleColor: subtitleAccentColor,
            onSelectQueuePane: nil,
            onClose: onClose
          )
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .allowsHitTesting(!showLyricsOverlay)
          .accessibilityHidden(showLyricsOverlay)

          if showLyricsOverlay {
            LyricsView(
              isOverlay: true,
              onDone: {
                withAnimation(.easeInOut(duration: 0.2)) {
                  showLyricsOverlay = false
                }
              }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
            .transition(.move(edge: .bottom))
            .zIndex(5)
          }
        }
      }
      .frame(width: proxy.size.width, height: proxy.size.height)
      .animation(TimbreMotion.viewSwitch(reduceMotion: reduceMotion), value: showLyricsOverlay)
      .onChange(of: twoColumn) { _, isTwoColumn in
        if isTwoColumn && showLyricsOverlay {
          showLyricsOverlay = false
          sidePane = .lyrics
        }
      }
    }
    .ignoresSafeArea()
    .background {
      ArtworkBlurredGradientBackdrop(
        initialArtwork: initialArtwork,
        initialPalette: initialPalette,
        onPaletteExtracted: { titleTint, subtitleTint in
          titleAccentColor = titleTint
          subtitleAccentColor = subtitleTint
        }
      )
    }
    .environment(\.colorScheme, .dark)
    .environment(\.playerScrubberFillColor, titleAccentColor)
    .environment(\.playerLyricsHighlightColor, titleAccentColor)
    .environment(\.playerLyricsSecondaryColor, subtitleAccentColor.opacity(0.62))
    .toolbar(.hidden, for: .windowToolbar)
    .modifier(NewPlaylistAlert())
    .modifier(SongInfoHostModifier())
    .modifier(DeleteConfirmHostModifier())
    .task(id: "\(player?.currentTrack?.id ?? "")#\(lyricsHeaderRevision)") {
      await refreshHeaderLyrics()
    }
    .onReceive(NotificationCenter.default.publisher(for: .timbreLyricsDidChange)) { note in
      let changedID = note.object as? String
      if changedID == nil || changedID == player?.currentTrack?.id {
        lyricsHeaderRevision += 1
      }
    }
    .fileImporter(
      isPresented: $showLyricsImporter,
      allowedContentTypes: [.plainText, .text, UTType(filenameExtension: "lrc") ?? .data]
    ) { result in
      guard case .success(let url) = result, let id = player?.currentTrack?.id else { return }
      do {
        try lyricsStore.importLyrics(from: url, trackID: id)
        NotificationCenter.default.post(name: .timbreLyricsDidChange, object: id)
        lyricsHeaderRevision += 1
      } catch {
        lyricsImportError = error.localizedDescription
      }
    }
    .sheet(isPresented: $showLyricsCloudSearch) {
      if let track = player?.currentTrack {
        let audioURL = library?.url(for: track)
        let canExport = lyricsStore.canExportSidecar(for: audioURL)
        CloudLyricsPickerSheet(track: track, canExportSidecar: canExport) { text, exportSidecar in
          try lyricsStore.saveImportedLyrics(text: text, trackID: track.id)
          if exportSidecar, let audioURL {
            try lyricsStore.exportSidecarLyrics(text: text, for: audioURL)
          }
          NotificationCenter.default.post(name: .timbreLyricsDidChange, object: track.id)
          lyricsHeaderRevision += 1
        }
        .environment(\.languageManager, languageManager)
        .environment(\.locale, languageManager.effectiveLocale)
        .applyTheme(themeManager)
      }
    }
    .alert(
      L10n.tr("Lyrics Action Failed"),
      isPresented: Binding(
        get: { lyricsImportError != nil }, set: { if !$0 { lyricsImportError = nil } })
    ) {
      Button(L10n.tr("OK"), role: .cancel) {}
    } message: {
      Text(lyricsImportError ?? "")
    }
  }

  private func refreshHeaderLyrics() async {
    guard let track = player?.currentTrack, let library else {
      headerLyrics = nil
      headerLyricsSource = nil
      return
    }
    let embedded = await library.embeddedLyrics(for: track)
    guard track.id == player?.currentTrack?.id else { return }
    let found = lyricsStore.lyrics(
      trackID: track.id,
      fileURL: library.url(for: track),
      embedded: embedded,
      trackTitle: track.title,
      trackArtist: track.artist
    )
    headerLyrics = found?.0
    headerLyricsSource = found?.1
  }

  private var sideColumn: some View {
    VStack(spacing: 0) {
      HStack(spacing: 10) {
        RoundedSidePaneSwitcher(
          selection: Binding(
            get: { sidePane },
            set: { newValue in
              guard newValue != sidePane else { return }
              withAnimation(TimbreMotion.viewSwitch(reduceMotion: reduceMotion)) {
                sidePane = newValue
              }
            }
          )
        )

        if sidePane == .lyrics {
          lyricsHeaderMenuButton
        } else {
          sidePaneMenuButton
        }
      }
      .padding(.top, 24)
      .padding(.bottom, 6)
      .padding(.horizontal, 20)

      ZStack {
        LyricsView(embedded: true, allowsHoverTranslationToggle: true)
          .background(Color.clear)
          .opacity(sidePane == .lyrics ? 1 : 0)
          .offset(x: reduceMotion ? 0 : (sidePane == .lyrics ? 0 : -TimbreMotion.peerSlideOffset))
          .allowsHitTesting(sidePane == .lyrics)
          .accessibilityHidden(sidePane != .lyrics)

        NavigationStack {
          QueuesView(
            embeddedInInspector: true,
            isFullPlayerInspector: true,
            autoScrollToPlayingTrack: sidePane == .queue
          )
          .modifier(InlineNavTitleDisplayModifier())
          .scrollContentBackground(.hidden)
          .background(Color.clear)
          .background {
            TransparentNavigationContainerApplier(
              isEnabled: true,
              refreshTrigger: sidePane
            )
            .allowsHitTesting(false)
          }
        }
        .background(Color.clear)
        .opacity(sidePane == .queue ? 1 : 0)
        .offset(x: reduceMotion ? 0 : (sidePane == .queue ? 0 : TimbreMotion.peerSlideOffset))
        .allowsHitTesting(sidePane == .queue)
        .accessibilityHidden(sidePane != .queue)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(Color.clear)
      .clipped()
      .animation(TimbreMotion.viewSwitch(reduceMotion: reduceMotion), value: sidePane)
    }
    .background(Color.clear)
  }

  @ViewBuilder
  private var lyricsHeaderMenuButton: some View {
    Menu {
      LyricsMenuContent(
        lyrics: headerLyrics,
        source: headerLyricsSource,
        showImporter: $showLyricsImporter,
        showCloudSearch: $showLyricsCloudSearch,
        importError: $lyricsImportError,
        onLyricsChanged: { lyricsHeaderRevision += 1 }
      )
    } label: {
      Image(systemName: "ellipsis.circle")
        .font(.body.weight(.medium))
        .foregroundStyle(Color.white.opacity(0.95))
        .frame(width: 28, height: 28)
        .contentShape(Circle())
        .applyMenuCircleGlass()
    }
    .buttonStyle(.plain)
    .disabled(player?.currentTrack == nil)
    .accessibilityLabel(L10n.tr("Lyrics Options"))
  }

  @ViewBuilder
  private var sidePaneMenuButton: some View {
    Menu {
      if sidePane == .lyrics {
        Button(L10n.tr("Queue")) {
          withAnimation(TimbreMotion.viewSwitch(reduceMotion: reduceMotion)) {
            sidePane = .queue
          }
        }
      } else {
        Button(L10n.tr("Lyrics")) {
          withAnimation(TimbreMotion.viewSwitch(reduceMotion: reduceMotion)) {
            sidePane = .lyrics
          }
        }
      }
      if let track = player?.currentTrack {
        Divider()
        TrackMenuItems(ids: [track.id], favouriteID: track.id)
      }
    } label: {
      Image(systemName: "ellipsis.circle")
        .font(.body.weight(.medium))
        .foregroundStyle(Color.white.opacity(0.95))
        .frame(width: 28, height: 28)
        .contentShape(Circle())
        .applyMenuCircleGlass()
    }
    .buttonStyle(.plain)
    .accessibilityLabel(L10n.tr("More options"))
  }
}

private struct TransparentNavigationContainerApplier<Trigger: Equatable>: NSViewRepresentable {
  let isEnabled: Bool
  let refreshTrigger: Trigger

  func makeNSView(context: Context) -> NSView {
    let view = NSView(frame: .zero)
    view.alphaValue = 0.001
    DispatchQueue.main.async {
      applyTransparency(to: view)
    }
    return view
  }

  func updateNSView(_ nsView: NSView, context: Context) {
    DispatchQueue.main.async {
      applyTransparency(to: nsView)
    }
  }

  private func applyTransparency(to anchorView: NSView) {
    guard isEnabled else { return }
    var current: NSView? = anchorView
    var depth = 0
    while let view = current, depth < 8 {
      view.wantsLayer = true
      view.layer?.backgroundColor = NSColor.clear.cgColor
      if let scrollView = view as? NSScrollView {
        scrollView.drawsBackground = false
        scrollView.backgroundColor = .clear
      }
      current = view.superview
      depth += 1
    }
  }
}

private struct RoundedSidePaneSwitcher: View {
  @Binding var selection: FullPlayerView.SidePane
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Namespace private var pillNamespace
  @State private var hoveredPane: FullPlayerView.SidePane?

  var body: some View {
    HStack(spacing: 4) {
      ForEach(FullPlayerView.SidePane.allCases) { pane in
        let isSelected = selection == pane
        let isHovered = hoveredPane == pane
        Button {
          selection = pane
        } label: {
          Text(pane.localizedTitle)
            .font(.subheadline.weight(isSelected ? .semibold : .medium))
            .foregroundStyle(isSelected ? Color.white : Color.white.opacity(0.80))
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background {
              if isSelected {
                Capsule()
                  .fill(Color.white.opacity(0.16))
                  .matchedGeometryEffect(
                    id: "activePanePill",
                    in: pillNamespace,
                    isSource: true
                  )
              } else if isHovered {
                Capsule()
                  .fill(Color.white.opacity(0.08))
              }
            }
            .clipShape(Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
          hoveredPane = hovering ? pane : (hoveredPane == pane ? nil : hoveredPane)
        }
      }
    }
    .padding(3)
    .applySwitcherGlass()
    .animation(TimbreMotion.microInteraction(reduceMotion: reduceMotion), value: selection)
    .animation(TimbreMotion.microInteraction(reduceMotion: reduceMotion), value: hoveredPane)
  }
}

private struct TranslucentLGCircleModifier: ViewModifier {
  func body(content: Content) -> some View {
    Group {
      if #available(macOS 26.0, *) {
        content
          .glassEffect(.regular.tint(Color.white.opacity(0.07)).interactive(), in: .circle)
      } else {
        content
          .background(Color.white.opacity(0.08), in: Circle())
      }
    }
    .overlay {
      Circle()
        .strokeBorder(
          LinearGradient(
            colors: [
              Color.white.opacity(0.15),
              Color.white.opacity(0.04),
              Color.white.opacity(0.12),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
          ),
          lineWidth: 0.55
        )
        .allowsHitTesting(false)
    }
  }
}

private struct TranslucentLGCapsuleModifier: ViewModifier {
  func body(content: Content) -> some View {
    Group {
      if #available(macOS 26.0, *) {
        content
          .glassEffect(.regular.tint(Color.white.opacity(0.06)), in: .capsule)
      } else {
        content
          .background(Capsule().fill(Color.white.opacity(0.07)))
      }
    }
    .overlay {
      Capsule()
        .strokeBorder(
          LinearGradient(
            colors: [
              Color.white.opacity(0.15),
              Color.white.opacity(0.04),
              Color.white.opacity(0.12),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
          ),
          lineWidth: 0.55
        )
        .allowsHitTesting(false)
    }
    .clipShape(Capsule())
  }
}

extension View {
  fileprivate func applyCloseButtonCircleGlass(isHovered: Bool, isPressed: Bool) -> some View {
    self
      .modifier(TranslucentLGCircleModifier())
      .overlay {
        Circle()
          .fill(
            isPressed
              ? Color.white.opacity(0.16)
              : (isHovered ? Color.white.opacity(0.07) : .clear)
          )
          .allowsHitTesting(false)
      }
  }

  fileprivate func applySwitcherGlass() -> some View {
    modifier(TranslucentLGCapsuleModifier())
  }

  fileprivate func applyMenuCircleGlass() -> some View {
    modifier(TranslucentLGCircleModifier())
  }
}

private struct InlineNavTitleDisplayModifier: ViewModifier {
  func body(content: Content) -> some View {
    content
  }
}

private struct CenteredFadingDivider: View {
  var body: some View {
    Rectangle()
      .fill(Color.white.opacity(0.18))
      .frame(width: 1)
      .frame(maxHeight: .infinity)
      .mask {
        LinearGradient(
          stops: [
            .init(color: .clear, location: 0.0),
            .init(color: .black, location: 0.18),
            .init(color: .black, location: 0.82),
            .init(color: .clear, location: 1.0),
          ],
          startPoint: .top,
          endPoint: .bottom
        )
      }
      .padding(.vertical, 20)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
  }
}

private struct CloseButtonPressStyle: ButtonStyle {
  @Binding var isPressed: Bool

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .onChange(of: configuration.isPressed) { _, pressed in
        isPressed = pressed
      }
  }
}

private struct FullPlayerSkipButton: View {
  enum Direction {
    case previous
    case next
  }

  let title: String
  let direction: Direction
  let font: Font
  let foreground: Color
  let width: CGFloat
  let height: CGFloat
  let action: () -> Void

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
        .contentShape(Rectangle())
    }
    .buttonStyle(FullPlayerSkipButtonStyle(reduceMotion: reduceMotion))
    .accessibilityLabel(title)
  }

  private func triggerSlide() {
    guard !reduceMotion else {
      slideOffset = 0
      return
    }
    withAnimation(.easeOut(duration: 0.11)) {
      slideOffset = sign * 5
    } completion: {
      withAnimation(.spring(response: 0.28, dampingFraction: 0.76)) {
        slideOffset = 0
      }
    }
  }
}

private struct FullPlayerSkipButtonStyle: ButtonStyle {
  let reduceMotion: Bool

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(!reduceMotion && configuration.isPressed ? 0.92 : 1.0)
      .animation(
        reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.72),
        value: configuration.isPressed
      )
  }
}

private struct FullPlayerPlayPauseButtonStyle: ButtonStyle {
  let reduceMotion: Bool

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(!reduceMotion && configuration.isPressed ? 0.95 : 1.0)
      .animation(
        reduceMotion ? nil : .spring(response: 0.20, dampingFraction: 0.78),
        value: configuration.isPressed
      )
  }
}

private struct PlayerPage: View {
  let showsClose: Bool
  let activeSidePane: FullPlayerView.SidePane?
  let isLyricsOverlayOpen: Bool
  let titleColor: Color
  let subtitleColor: Color
  let onSelectQueuePane: (() -> Void)?
  let onClose: (() -> Void)?
  @Environment(PlayerController.self) private var player
  @Environment(LibraryStore.self) private var library
  @Environment(QueueStore.self) private var queues
  @Environment(\.themeManager) private var themeManager
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.dismiss) private var dismiss
  @State private var isCloseHovered = false
  @State private var isClosePressed = false
  @State private var isClosing = false
  @State private var artworkDragOffset: CGFloat = 0

  private let lowerSectionHorizontalPadding: CGFloat = 46

  var body: some View {
    VStack(spacing: 10) {
      if showsClose {
        HStack {
          closeButton
          Spacer()
        }
        .zIndex(10)
      }
      if let track = player.currentTrack {
        ArtworkView(artworkKey: track.artworkKey)
          .id(track.id)
          .padding(.horizontal, 12)
          .offset(x: reduceMotion ? 0 : artworkDragOffset)
          .frame(maxHeight: .infinity)
          .contentShape(Rectangle())
          .gesture(
            DragGesture(minimumDistance: 24)
              .onChanged { value in
                guard abs(value.translation.width) > abs(value.translation.height) * 1.15 else {
                  return
                }
                artworkDragOffset = reduceMotion ? 0 : value.translation.width * 0.35
              }
              .onEnded { value in
                if abs(value.translation.width) > abs(value.translation.height) {
                  if value.translation.width < -60 || value.predictedEndTranslation.width < -100 {
                    player.next()
                  } else if value.translation.width > 60
                    || value.predictedEndTranslation.width > 100
                  {
                    player.previous()
                  }
                }
                withAnimation(TimbreMotion.panelToggle(reduceMotion: reduceMotion)) {
                  artworkDragOffset = 0
                }
              }
          )
          .accessibilityLabel(L10n.tr("Artwork"))
          .zIndex(0)

        VStack(spacing: 12) {
          HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
              Text(track.title)
                .font(.title2.weight(.semibold))
                .foregroundStyle(titleColor)
                .lineLimit(2)
                .contentTransition(.opacity)
              Text("\(L10n.displayArtist(track.artist)) — \(L10n.displayAlbum(track.album))")
                .foregroundStyle(subtitleColor)
                .lineLimit(1)
                .contentTransition(.opacity)
            }
            .animation(TimbreMotion.contentChange(reduceMotion: reduceMotion), value: track.id)
            Spacer(minLength: 4)
            let isFavourite = library.isFavourite(track.id)
            Button {
              library.toggleFavourite(track.id)
            } label: {
              Image(systemName: isFavourite ? "heart.fill" : "heart")
                .font(.title2)
                .foregroundStyle(isFavourite ? titleColor : titleColor.opacity(0.82))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .contentTransition(.symbolEffect(.replace))
            .symbolEffect(.bounce, value: reduceMotion ? false : isFavourite)
            .accessibilityLabel(L10n.tr("Favourite"))

            Menu {
              TrackMenuItems(ids: [track.id], favouriteID: track.id)
            } label: {
              Image(systemName: "ellipsis.circle")
                .font(.title2)
                .foregroundStyle(titleColor.opacity(0.88))
                .frame(width: 36, height: 36)
                .clipShape(Circle())
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.tr("Song options"))
          }

          PlaybackScrubber()
            .tint(titleColor)
            .foregroundStyle(titleColor)
          transport
          if let activeQueue = queues.active {
            HStack(spacing: 0) {
              MarqueeText(
                text: L10n.displayQueueName(activeQueue.name),
                font: .footnote,
                alignment: .center
              )
              if !positionText.isEmpty {
                Text(" · " + positionText)
                  .lineLimit(1)
                  .fixedSize(horizontal: true, vertical: false)
                  .layoutPriority(1)
              }
            }
            .font(.footnote)
            .foregroundStyle(subtitleColor)
            .frame(maxWidth: .infinity)
          }
        }
        .padding(.horizontal, lowerSectionHorizontalPadding)
      } else {
        ContentUnavailableView(
          L10n.tr("Nothing Playing"), systemImage: "music.note",
          description: Text(L10n.tr("Pick a song from your library.")))
        if let onSelectQueuePane {
          Button(L10n.tr("Queues"), systemImage: "list.bullet", action: onSelectQueuePane)
        }
      }
    }
    .frame(maxWidth: 560)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .padding(.horizontal, 24)
    .padding(.top, showsClose ? 24 : 20)
    .padding(.bottom, 14)
  }

  private func performClose() {
    guard !isClosing else { return }
    isClosing = true
    isClosePressed = false

    if let onClose {
      onClose()
    } else {
      dismiss()
    }
  }

  private var closeButton: some View {
    Button(action: performClose) {
      Image(systemName: "chevron.down")
        .font(.title3.weight(.semibold))
        .foregroundStyle(Color.white.opacity(0.95))
        .frame(width: 36, height: 36)
        .clipShape(Circle())
        .contentShape(Circle())
        .applyCloseButtonCircleGlass(
          isHovered: isCloseHovered,
          isPressed: isClosePressed
        )
    }
    .buttonStyle(CloseButtonPressStyle(isPressed: $isClosePressed))
    .modifier(ConditionalCancelShortcutModifier(enabled: !isLyricsOverlayOpen))
    .accessibilityLabel(L10n.tr("Close"))
    .help(L10n.tr("Close"))
    .onHover { isCloseHovered = $0 }
    .animation(
      TimbreMotion.microInteraction(reduceMotion: reduceMotion),
      value: isCloseHovered
    )
  }

  private var positionText: String {
    guard let activeQueue = queues.active,
      let index = activeQueue.currentIndex
    else { return "" }
    return L10n.tr("%@ of %@", String(index + 1), String(activeQueue.trackIDs.count))
  }

  private var transport: some View {
    let queue = queues.active
    let isShuffleOn = queue?.shuffle ?? false
    let repeatMode = queue?.repeatMode ?? .off
    return HStack {
      Button {
        player.toggleShuffle()
      } label: {
        Image(systemName: "shuffle")
          .font(.title3)
          .foregroundStyle(isShuffleOn ? titleColor : titleColor.opacity(0.65))
          .frame(width: 44, height: 44)
          .contentShape(Rectangle())
      }
      .buttonStyle(.borderless)
      .disabled(queue == nil)
      .accessibilityLabel(L10n.tr("Shuffle"))

      Spacer()

      FullPlayerSkipButton(
        title: L10n.tr("Previous"),
        direction: .previous,
        font: .system(size: 26),
        foreground: titleColor,
        width: 48,
        height: 48
      ) {
        player.previous()
      }
      .disabled(queue == nil)

      Spacer()

      Button {
        player.togglePlayPause()
      } label: {
        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
          .font(.system(size: 46))
          .foregroundStyle(titleColor)
          .contentTransition(.symbolEffect(.replace))
          .animation(TimbreMotion.symbolToggle(reduceMotion: reduceMotion), value: player.isPlaying)
          .frame(width: 58, height: 58)
          .contentShape(Circle())
      }
      .buttonStyle(FullPlayerPlayPauseButtonStyle(reduceMotion: reduceMotion))
      .accessibilityLabel(L10n.tr("Play or Pause"))

      Spacer()

      FullPlayerSkipButton(
        title: L10n.tr("Next"),
        direction: .next,
        font: .system(size: 26),
        foreground: titleColor,
        width: 48,
        height: 48
      ) {
        player.next()
      }
      .disabled(queue == nil)

      Spacer()

      Button {
        player.cycleRepeat()
      } label: {
        Image(systemName: repeatMode == .one ? "repeat.1" : "repeat")
          .font(.title3)
          .foregroundStyle(repeatMode == .off ? titleColor.opacity(0.65) : titleColor)
          .frame(width: 44, height: 44)
          .contentShape(Rectangle())
      }
      .buttonStyle(.borderless)
      .disabled(queue == nil)
      .contentTransition(.symbolEffect(.replace))
      .accessibilityLabel(L10n.tr("Repeat"))
    }
  }
}

private struct ConditionalCancelShortcutModifier: ViewModifier {
  let enabled: Bool

  @ViewBuilder
  func body(content: Content) -> some View {
    if enabled {
      content.keyboardShortcut(.cancelAction)
    } else {
      content
    }
  }
}

private struct ArtworkBlurredGradientBackdrop: View {
  var onPaletteExtracted: ((Color, Color) -> Void)? = nil

  @Environment(PlayerController.self) private var player
  @Environment(LibraryStore.self) private var library
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var backdropImage: NSImage?
  @State private var palette: PlayerExtractedPalette
  @State private var didSeedInitialTrack = false
  @State private var allowTrackPaletteCrossfade = false

  init(
    initialArtwork: NSImage? = nil,
    initialPalette: PlayerExtractedPalette = .fallback,
    onPaletteExtracted: ((Color, Color) -> Void)? = nil
  ) {
    self.onPaletteExtracted = onPaletteExtracted
    _palette = State(initialValue: initialPalette)
    if let initialArtwork {
      _backdropImage = State(
        initialValue: PlayerPaletteCache.blurredBackdropImage(
          forKey: nil, artwork: initialArtwork, radius: 28))
    } else {
      _backdropImage = State(initialValue: nil)
    }
  }

  var body: some View {
    let key = player.currentTrack?.artworkKey
    ZStack {
      LinearGradient(
        colors: [
          palette.accent.opacity(0.55),
          palette.primary.opacity(0.92),
          palette.secondary,
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
      )
      .animation(
        (!reduceMotion && allowTrackPaletteCrossfade) ? .easeInOut(duration: 0.25) : nil,
        value: palette
      )

      if let backdropImage {
        Color.clear
          .overlay {
            Image(nsImage: backdropImage)
              .resizable()
              .scaledToFill()
              .scaleEffect(1.12)
              .saturation(1.22)
              .opacity(0.58)
          }
          .clipped()
      }

      RadialGradient(
        colors: [
          palette.accent.opacity(0.32),
          Color.clear,
        ],
        center: .topTrailing,
        startRadius: 20,
        endRadius: 640
      )
      .animation(
        (!reduceMotion && allowTrackPaletteCrossfade) ? .easeInOut(duration: 0.25) : nil,
        value: palette
      )

      LinearGradient(
        colors: [
          Color.black.opacity(0.28),
          Color.black.opacity(0.46),
        ],
        startPoint: .top,
        endPoint: .bottom
      )
    }
    .background(Color(red: 0.10, green: 0.08, blue: 0.14))
    .ignoresSafeArea()
    .clipped()
    .allowsHitTesting(false)
    .accessibilityHidden(true)
    .task(id: key) {
      await applyArtworkAsync(for: key)
    }
    .onAppear {
      didSeedInitialTrack = true
      DispatchQueue.main.async {
        allowTrackPaletteCrossfade = true
      }
    }
  }

  private func applyArtworkAsync(for key: String?) async {
    guard let key, let loaded = library.artwork.image(forKey: key) else {
      backdropImage = nil
      palette = .fallback
      onPaletteExtracted?(
        PlayerExtractedPalette.fallback.titleTint,
        PlayerExtractedPalette.fallback.subtitleTint
      )
      return
    }

    let result = await Task.detached(priority: .userInitiated) {
      let extracted = PlayerPaletteCache.palette(forKey: key, artwork: loaded)
      let image = PlayerPaletteCache.blurredBackdropImage(forKey: key, artwork: loaded, radius: 28)
      return (extracted, image)
    }.value

    guard !Task.isCancelled else { return }
    palette = result.0
    backdropImage = result.1
    onPaletteExtracted?(result.0.titleTint, result.0.subtitleTint)
  }
}

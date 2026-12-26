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
  private static let sharedCIContext = CIContext(options: [.useSoftwareRenderer: false])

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
    var rect = NSRect(origin: .zero, size: image.size)
    guard let cgSource = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else {
      return nil
    }
    let ciImage = CIImage(cgImage: cgSource)
    let filter = CIFilter(name: "CIGaussianBlur")
    filter?.setValue(ciImage, forKey: kCIInputImageKey)
    filter?.setValue(radius, forKey: kCIInputRadiusKey)
    guard let output = filter?.outputImage else { return nil }
    let extent = ciImage.extent.insetBy(dx: -radius * 1.5, dy: -radius * 1.5)
    let cropped = output.cropped(to: extent)
    guard let cgImage = sharedCIContext.createCGImage(cropped, from: extent) else { return nil }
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
  var isPresented: Bool = true
  var isTransitioning: Bool = false
  var onClose: (() -> Void)? = nil

  enum SidePane: String, CaseIterable, Identifiable {
    case lyrics = "Lyrics"
    case queue = "Queue"
    var id: String { rawValue }

    @MainActor
    var localizedTitle: String { L10n.tr(rawValue) }

    var systemImage: String {
      switch self {
      case .lyrics: return "quote.bubble"
      case .queue: return "list.bullet"
      }
    }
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
  @State private var cachedHeaderLyricsByTrackID: [String: (Lyrics?, LyricsSource?)] = [:]
  @State private var lyricsPreferences = LyricsPreferencesStore()
  @State private var titleAccentColor: Color
  @State private var subtitleAccentColor: Color
  @State private var pendingTwoColumnReset = false

  private let initialArtwork: NSImage?
  private let initialArtworkKey: String?
  private let initialPalette: PlayerExtractedPalette

  init(
    initialArtwork: NSImage? = nil,
    initialArtworkKey: String? = nil,
    initialPalette: PlayerExtractedPalette? = nil,
    isPresented: Bool = true,
    isTransitioning: Bool = false,
    onClose: (() -> Void)? = nil
  ) {
    self.isPresented = isPresented
    self.isTransitioning = isTransitioning
    self.onClose = onClose
    self.initialArtwork = initialArtwork
    self.initialArtworkKey = initialArtworkKey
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
              showsClose: false,
              activeSidePane: sidePane,
              isLyricsOverlayOpen: false,
              isTransitioning: isTransitioning,
              titleColor: titleAccentColor,
              subtitleColor: subtitleAccentColor,
              headerLyrics: headerLyrics,
              headerLyricsSource: headerLyricsSource,
              showLyricsImporter: $showLyricsImporter,
              showLyricsCloudSearch: $showLyricsCloudSearch,
              lyricsImportError: $lyricsImportError,
              onLyricsChanged: { lyricsHeaderRevision += 1 },
              onSelectQueuePane: {
                withAnimation(TimbreMotion.viewSwitch(reduceMotion: reduceMotion)) {
                  sidePane = .queue
                }
              },
              onClose: onClose
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            sideColumn(onClose: onClose)
              .frame(maxWidth: .infinity, maxHeight: .infinity)
          }
        } else {
          PlayerPage(
            showsClose: onClose != nil,
            activeSidePane: nil,
            isLyricsOverlayOpen: showLyricsOverlay,
            isTransitioning: isTransitioning,
            titleColor: titleAccentColor,
            subtitleColor: subtitleAccentColor,
            headerLyrics: headerLyrics,
            headerLyricsSource: headerLyricsSource,
            showLyricsImporter: $showLyricsImporter,
            showLyricsCloudSearch: $showLyricsCloudSearch,
            lyricsImportError: $lyricsImportError,
            onLyricsChanged: { lyricsHeaderRevision += 1 },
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
        guard isTwoColumn, showLyricsOverlay, !pendingTwoColumnReset else { return }
        pendingTwoColumnReset = true
        DispatchQueue.main.async {
          showLyricsOverlay = false
          sidePane = .lyrics
          pendingTwoColumnReset = false
        }
      }
    }
    .background {
      ArtworkBlurredGradientBackdrop(
        initialArtwork: initialArtwork,
        initialArtworkKey: initialArtworkKey,
        initialPalette: initialPalette,
        isTransitioning: isTransitioning,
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
    .modifier(NewPlaylistAlert())
    .modifier(SongInfoHostModifier())
    .modifier(DeleteConfirmHostModifier())
    .task(id: "\(player?.currentTrack?.id ?? "")#\(lyricsHeaderRevision)#\(isTransitioning)") {
      guard !isTransitioning else { return }
      await refreshHeaderLyrics()
    }
    .onReceive(NotificationCenter.default.publisher(for: .timbreLyricsDidChange)) { note in
      let changedID = note.object as? String
      if changedID == nil || changedID == player?.currentTrack?.id {
        if changedID == nil {
          lyricsPreferences.reload()
        }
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
        CloudLyricsPickerSheet(
          track: track,
          canExportSidecar: canExport,
          preferences: lyricsPreferences
        ) { text, exportSidecar in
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

  private func bottomFadeMask(height: CGFloat) -> some View {
    let fadeHeight = max(min(58, height * 0.25), 0)
    return VStack(spacing: 0) {
      Color.black
      LinearGradient(
        colors: [.black, .clear],
        startPoint: .top,
        endPoint: .bottom
      )
      .frame(height: fadeHeight)
    }
  }

  private func refreshHeaderLyrics() async {
    guard let track = player?.currentTrack, let library else {
      headerLyrics = nil
      headerLyricsSource = nil
      return
    }
    if lyricsHeaderRevision == 0, let cached = cachedHeaderLyricsByTrackID[track.id] {
      headerLyrics = cached.0
      headerLyricsSource = cached.1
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
    let pair: (Lyrics?, LyricsSource?) = (found?.0, found?.1)
    cachedHeaderLyricsByTrackID[track.id] = pair
    headerLyrics = pair.0
    headerLyricsSource = pair.1
  }

  private func sideColumn(onClose: (() -> Void)?) -> some View {
    let isLyrics = sidePane == .lyrics
    let isQueue = sidePane == .queue

    return ZStack(alignment: .bottomTrailing) {
      ZStack {
        LyricsView(embedded: true, allowsHoverTranslationToggle: true)
          .environment(\.isFullPlayerLyrics, true)
          .padding(.leading, 32)
          .padding(.trailing, 80)
          .padding(.top, 60)
          .background(Color.clear)
          .opacity(isLyrics ? 1 : 0)
          .offset(x: reduceMotion ? 0 : (isLyrics ? 0 : -TimbreMotion.peerSlideOffset))
          .allowsHitTesting(isLyrics)
          .accessibilityHidden(!isLyrics)

        QueuesView(
          embeddedInInspector: true,
          isFullPlayerInspector: true,
          autoScrollToPlayingTrack: isQueue,
          showsToolbarActions: false
        )
        .padding(.leading, 32)
        .padding(.trailing, 80)
        .padding(.top, 60)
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
        .background(Color.clear)
        .mask {
          GeometryReader { proxy in
            bottomFadeMask(height: proxy.size.height)
          }
        }
        .opacity(isQueue ? 1 : 0)
        .offset(x: reduceMotion ? 0 : (isQueue ? 0 : TimbreMotion.peerSlideOffset))
        .allowsHitTesting(isQueue)
        .accessibilityHidden(!isQueue)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(Color.clear)
      .clipped()

      CombinedSidePaneCapsule(
        selection: Binding(
          get: { sidePane },
          set: { newValue in
            guard newValue != sidePane else { return }
            withAnimation(TimbreMotion.viewSwitch(reduceMotion: reduceMotion)) {
              sidePane = newValue
            }
          }
        ),
        isTransitioning: isTransitioning,
        onClose: onClose
      )
      .padding(.trailing, 24)
      .padding(.bottom, 14)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Color.clear)
    .animation(
      isTransitioning ? nil : TimbreMotion.viewSwitch(reduceMotion: reduceMotion),
      value: sidePane
    )
    .onDisappear {
    }
  }

  private struct SidePaneCloseButton: View {
    var isTransitioning: Bool = false
    var onClose: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @State private var isHovered = false
    @State private var isPressed = false
    @State private var isClosing = false

    private func performClose() {
      guard !isClosing, !isTransitioning else { return }
      isClosing = true
      isPressed = false
      if let onClose {
        onClose()
      } else {
        dismiss()
      }
    }

    var body: some View {
      Button(action: performClose) {
        Image(systemName: "xmark")
          .font(.body.weight(.semibold))
          .foregroundStyle(Color.white.opacity(0.95))
          .frame(width: 32, height: 32)
          .clipShape(Circle())
          .contentShape(Circle())
          .applyCloseButtonCircleGlass(
            isHovered: isHovered,
            isPressed: isPressed,
            isTransitioning: isTransitioning
          )
      }
      .buttonStyle(CloseButtonPressStyle(isPressed: $isPressed))
      .keyboardShortcut(.cancelAction)
      .accessibilityLabel(L10n.tr("Close"))
      .help(L10n.tr("Close"))
      .onHover { isHovered = $0 }
      .animation(
        isTransitioning ? nil : TimbreMotion.microInteraction(reduceMotion: reduceMotion),
        value: isHovered
      )
      .onChange(of: isTransitioning) { _, active in
        if !active {
          isClosing = false
          isPressed = false
        }
      }
    }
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
        .applyMenuCircleGlass(isTransitioning: isTransitioning)
    }
    .buttonStyle(.plain)
    .disabled(player?.currentTrack == nil)
    .accessibilityLabel(L10n.tr("Lyrics Options"))
  }

  @ViewBuilder
  private var sidePaneMenuButton: some View {
    Menu {
      if let track = player?.currentTrack {
        TrackMenuItems(ids: [track.id], favouriteID: track.id)
      }
    } label: {
      Image(systemName: "ellipsis.circle")
        .font(.body.weight(.medium))
        .foregroundStyle(Color.white.opacity(0.95))
        .frame(width: 28, height: 28)
        .contentShape(Circle())
        .applyMenuCircleGlass(isTransitioning: isTransitioning)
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
    if isEnabled {
      DispatchQueue.main.async {
        applyTransparency(to: view)
      }
    }
    return view
  }

  func updateNSView(_ nsView: NSView, context: Context) {
    guard isEnabled else { return }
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


private struct CombinedSidePaneCapsule: View {
  @Binding var selection: FullPlayerView.SidePane
  var isTransitioning: Bool = false
  var onClose: (() -> Void)? = nil

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.dismiss) private var dismiss
  @State private var isHoveredToggle = false
  @State private var isHoveredClose = false
  @State private var isPressedClose = false
  @State private var isClosing = false

  private var nextPane: FullPlayerView.SidePane {
    selection == .lyrics ? .queue : .lyrics
  }

  private func performClose() {
    guard !isClosing, !isTransitioning else { return }
    isClosing = true
    isPressedClose = false
    if let onClose {
      onClose()
    } else {
      dismiss()
    }
  }

  var body: some View {
    HStack(spacing: 4) {
      Button {
        withAnimation(TimbreMotion.viewSwitch(reduceMotion: reduceMotion)) {
          selection = nextPane
        }
      } label: {
        Image(systemName: selection.systemImage)
          .font(.system(size: 15, weight: .semibold))
          .symbolVariant(.fill)
          .foregroundStyle(Color.white)
          .contentTransition(.symbolEffect(.replace))
          .frame(width: 44, height: 34)
          .background {
            Capsule()
              .fill(Color.white.opacity(isHoveredToggle ? 0.24 : 0.16))
          }
          .clipShape(Capsule())
          .contentShape(Capsule())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(
        selection == .lyrics ? L10n.tr("Switch to Queue") : L10n.tr("Switch to Lyrics")
      )
      .help(nextPane.localizedTitle)
      .onHover { isHoveredToggle = $0 }

      Button(action: performClose) {
        Image(systemName: "xmark")
          .font(.system(size: 14, weight: .semibold))
          .foregroundStyle(Color.white.opacity(0.95))
          .frame(width: 36, height: 34)
          .background {
            Capsule()
              .fill(
                isPressedClose
                  ? Color.white.opacity(0.24)
                  : (isHoveredClose ? Color.white.opacity(0.14) : Color.clear)
              )
          }
          .clipShape(Capsule())
          .contentShape(Capsule())
      }
      .buttonStyle(CloseButtonPressStyle(isPressed: $isPressedClose))
      .keyboardShortcut(.cancelAction)
      .accessibilityLabel(L10n.tr("Close"))
      .help(L10n.tr("Close"))
      .onHover { isHoveredClose = $0 }
    }
    .padding(3)
    .applySwitcherGlass(isTransitioning: isTransitioning)
    .animation(
      isTransitioning ? nil : TimbreMotion.microInteraction(reduceMotion: reduceMotion),
      value: isHoveredToggle
    )
    .animation(
      isTransitioning ? nil : TimbreMotion.microInteraction(reduceMotion: reduceMotion),
      value: isHoveredClose
    )
    .onChange(of: isTransitioning) { _, active in
      if !active {
        isClosing = false
        isPressedClose = false
      }
    }
  }
}

private struct RoundedSidePaneSwitcher: View {
  @Binding var selection: FullPlayerView.SidePane
  var isTransitioning: Bool = false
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
          Image(systemName: pane.systemImage)
            .font(.system(size: 15, weight: isSelected ? .semibold : .medium))
            .symbolVariant(isSelected ? .fill : .none)
            .foregroundStyle(isSelected ? Color.white : Color.white.opacity(0.78))
            .frame(width: 40, height: 32)
            .background {
              if isSelected {
                Capsule()
                  .fill(Color.white.opacity(0.20))
                  .matchedGeometryEffect(
                    id: "activePanePill",
                    in: pillNamespace,
                    isSource: true
                  )
              } else if isHovered {
                Capsule()
                  .fill(Color.white.opacity(0.09))
              }
            }
            .clipShape(Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(pane.localizedTitle)
        .help(pane.localizedTitle)
        .onHover { hovering in
          hoveredPane = hovering ? pane : (hoveredPane == pane ? nil : hoveredPane)
        }
      }
    }
    .padding(4)
    .applySwitcherGlass(isTransitioning: isTransitioning)
    .animation(
      isTransitioning ? nil : TimbreMotion.microInteraction(reduceMotion: reduceMotion),
      value: selection
    )
    .animation(
      isTransitioning ? nil : TimbreMotion.microInteraction(reduceMotion: reduceMotion),
      value: hoveredPane
    )
  }
}

private struct TranslucentLGCircleModifier: ViewModifier {
  var isTransitioning: Bool = false

  func body(content: Content) -> some View {
    Group {
      if #available(macOS 26.0, *), !isTransitioning {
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
  var isTransitioning: Bool = false

  func body(content: Content) -> some View {
    Group {
      if #available(macOS 26.0, *), !isTransitioning {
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
  fileprivate func applyCloseButtonCircleGlass(
    isHovered: Bool, isPressed: Bool, isTransitioning: Bool = false
  ) -> some View {
    self
      .modifier(TranslucentLGCircleModifier(isTransitioning: isTransitioning))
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

  fileprivate func applySwitcherGlass(isTransitioning: Bool = false) -> some View {
    modifier(TranslucentLGCapsuleModifier(isTransitioning: isTransitioning))
  }

  fileprivate func applyMenuCircleGlass(isTransitioning: Bool = false) -> some View {
    modifier(TranslucentLGCircleModifier(isTransitioning: isTransitioning))
  }
}

private struct InlineNavTitleDisplayModifier: ViewModifier {
  func body(content: Content) -> some View {
    content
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

private enum TrackSwitchDirection {
  case forward
  case backward
}

private struct PlayerPage: View {
  let showsClose: Bool
  let activeSidePane: FullPlayerView.SidePane?
  let isLyricsOverlayOpen: Bool
  let isTransitioning: Bool
  let titleColor: Color
  let subtitleColor: Color
  let headerLyrics: Lyrics?
  let headerLyricsSource: LyricsSource?
  @Binding var showLyricsImporter: Bool
  @Binding var showLyricsCloudSearch: Bool
  @Binding var lyricsImportError: String?
  let onLyricsChanged: () -> Void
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
  @State private var switchDirection: TrackSwitchDirection = .forward
  @State private var isVolumeExpanded = false

  private let lowerSectionHorizontalPadding: CGFloat = 64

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
        ZStack {
          ArtworkView(artworkKey: track.artworkKey)
            .id(track.id)
            .transition(artworkTransition)
        }
        .shadow(color: .black.opacity(0.36), radius: 24, x: 0, y: 14)
        .compositingGroup()
        .scaleEffect(reduceMotion ? 1.0 : (player.isPlaying ? 1.0 : 0.80))
        .animation(
          isTransitioning || reduceMotion
            ? nil : .spring(response: 0.42, dampingFraction: 0.78),
          value: player.isPlaying
        )
        .animation(
          isTransitioning || reduceMotion
            ? nil : .spring(response: 0.38, dampingFraction: 0.86),
          value: track.id
        )
        .padding(.horizontal, 24)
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
                if value.translation.width > 60 || value.predictedEndTranslation.width > 100 {
                  switchDirection = .forward
                  player.next()
                } else if value.translation.width < -60
                  || value.predictedEndTranslation.width < -100
                {
                  switchDirection = .backward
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

        VStack(spacing: 8) {
          HStack(alignment: .center, spacing: 8) {
            ZStack(alignment: .leading) {
              VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                  .font(.title2.weight(.semibold))
                  .foregroundStyle(titleColor)
                  .lineLimit(2)
                Text("\(L10n.displayArtist(track.artist)) — \(L10n.displayAlbum(track.album))")
                  .font(.body)
                  .foregroundStyle(subtitleColor)
                  .lineLimit(1)
              }
              .id(track.id)
              .transition(metadataTransition)
            }
            .animation(
              isTransitioning || reduceMotion
                ? nil : .spring(response: 0.34, dampingFraction: 0.88),
              value: track.id
            )
            Spacer(minLength: 4)
            let isFavourite = library.isFavourite(track.id)
            HStack(spacing: 2) {
              Button {
                library.toggleFavourite(track.id)
              } label: {
                Image(systemName: isFavourite ? "heart.fill" : "heart")
                  .font(.title2)
                  .foregroundStyle(isFavourite ? titleColor : titleColor.opacity(0.82))
                  .frame(minWidth: 40, minHeight: 40)
                  .contentShape(Rectangle())
              }
              .buttonStyle(.borderless)
              .contentTransition(.symbolEffect(.replace))
              .symbolEffect(.bounce, value: reduceMotion ? false : isFavourite)
              .accessibilityLabel(L10n.tr("Favourite"))

              Menu {
                TrackMenuItems(ids: [track.id], favouriteID: track.id)
                Divider()
                Menu {
                  LyricsMenuContent(
                    lyrics: headerLyrics,
                    source: headerLyricsSource,
                    showImporter: $showLyricsImporter,
                    showCloudSearch: $showLyricsCloudSearch,
                    importError: $lyricsImportError,
                    onLyricsChanged: onLyricsChanged
                  )
                } label: {
                  Label(L10n.tr("Lyrics"), systemImage: "quote.bubble")
                }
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

              volumeButton
            }
            .opacity(isVolumeExpanded ? 0 : 1)
            .allowsHitTesting(!isVolumeExpanded)
            .accessibilityHidden(isVolumeExpanded)
            .overlay(alignment: .trailing) {
              if isVolumeExpanded {
                FullPlayerVolumePill(
                  volume: player.volume,
                  isMuted: player.isMuted,
                  tintColor: titleColor,
                  onToggleMute: { player.toggleMute() },
                  onChangeVolume: { newVal in
                    if player.isMuted && newVal > 0.001 {
                      player.toggleMute()
                    }
                    player.volume = Float(newVal)
                  },
                  onDismiss: {
                    withAnimation(
                      reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.84)
                    ) {
                      isVolumeExpanded = false
                    }
                  }
                )
                .transition(.scale(scale: 0.92, anchor: .trailing).combined(with: .opacity))
                .zIndex(10)
              }
            }
            .onChange(of: track.id) { _, _ in
              isVolumeExpanded = false
            }
            .onDisappear {
              isVolumeExpanded = false
            }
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
    .frame(maxWidth: 480)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .padding(.leading, 24)
    .padding(.trailing, showsClose ? 24 : 4)
    .padding(.top, showsClose ? 24 : 60)
    .padding(.bottom, 60)
    .onChange(of: isTransitioning) { _, active in
      if !active {
        isClosing = false
        isClosePressed = false
      }
    }
  }

  private var artworkTransition: AnyTransition {
    guard !reduceMotion else { return .opacity }
    switch switchDirection {
    case .forward:
      return .asymmetric(
        insertion: .scale(scale: 1.04)
          .combined(with: .offset(x: -20))
          .combined(with: .opacity),
        removal: .scale(scale: 0.92)
          .combined(with: .offset(x: 16))
          .combined(with: .opacity)
      )
    case .backward:
      return .asymmetric(
        insertion: .scale(scale: 1.04)
          .combined(with: .offset(x: 20))
          .combined(with: .opacity),
        removal: .scale(scale: 0.92)
          .combined(with: .offset(x: -16))
          .combined(with: .opacity)
      )
    }
  }

  private var metadataTransition: AnyTransition {
    guard !reduceMotion else { return .opacity }
    let sign: CGFloat = switchDirection == .forward ? -1 : 1
    return .asymmetric(
      insertion: .opacity
        .combined(with: .offset(x: sign * 8))
        .combined(with: .scale(scale: 0.985, anchor: .leading)),
      removal: .opacity
        .combined(with: .offset(x: -sign * 8))
        .combined(with: .scale(scale: 0.985, anchor: .leading))
    )
  }

  private func performClose() {
    guard !isClosing, !isTransitioning else { return }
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
          isPressed: isClosePressed,
          isTransitioning: isTransitioning
        )
    }
    .buttonStyle(CloseButtonPressStyle(isPressed: $isClosePressed))
    .modifier(ConditionalCancelShortcutModifier(enabled: !isLyricsOverlayOpen))
    .accessibilityLabel(L10n.tr("Close"))
    .help(L10n.tr("Close"))
    .onHover { isCloseHovered = $0 }
    .animation(
      isTransitioning ? nil : TimbreMotion.microInteraction(reduceMotion: reduceMotion),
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
        switchDirection = .backward
        player.previous()
      }
      .disabled(queue == nil)

      Spacer()

      Button {
        player.togglePlayPause()
      } label: {
        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
          .font(.system(size: 36))
          .foregroundStyle(titleColor)
          .contentTransition(.symbolEffect(.replace))
          .animation(TimbreMotion.symbolToggle(reduceMotion: reduceMotion), value: player.isPlaying)
          .frame(width: 48, height: 48)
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
        switchDirection = .forward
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
  var isTransitioning: Bool = false

  @Environment(PlayerController.self) private var player
  @Environment(LibraryStore.self) private var library
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var backdropImage: NSImage?
  @State private var activeKey: String?
  @State private var palette: PlayerExtractedPalette
  @State private var allowTrackPaletteCrossfade = false

  init(
    initialArtwork: NSImage? = nil,
    initialArtworkKey: String? = nil,
    initialPalette: PlayerExtractedPalette = .fallback,
    isTransitioning: Bool = false,
    onPaletteExtracted: ((Color, Color) -> Void)? = nil
  ) {
    self.onPaletteExtracted = onPaletteExtracted
    self.isTransitioning = isTransitioning
    _palette = State(initialValue: initialPalette)
    _activeKey = State(initialValue: initialArtworkKey)
    if let initialArtwork {
      _backdropImage = State(
        initialValue: PlayerPaletteCache.blurredBackdropImage(
          forKey: initialArtworkKey, artwork: initialArtwork, radius: 28))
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
          .id(activeKey ?? "none")
          .transition(.opacity)
      }

      LinearGradient(
        colors: [
          Color.black.opacity(0.28),
          Color.black.opacity(0.46),
        ],
        startPoint: .top,
        endPoint: .bottom
      )
    }
    .animation(
      (!reduceMotion && allowTrackPaletteCrossfade && !isTransitioning)
        ? .easeInOut(duration: 0.35) : nil,
      value: palette
    )
    .animation(
      (!reduceMotion && allowTrackPaletteCrossfade && !isTransitioning)
        ? .easeInOut(duration: 0.35) : nil,
      value: activeKey
    )
    .background(Color(red: 0.10, green: 0.08, blue: 0.14))
    .ignoresSafeArea()
    .clipped()
    .allowsHitTesting(false)
    .accessibilityHidden(true)
    .task(id: "\(key ?? "")#\(isTransitioning)") {
      if isTransitioning && backdropImage != nil && activeKey == key {
        return
      }
      await applyArtworkAsync(for: key)
    }
    .onAppear {
      DispatchQueue.main.async {
        allowTrackPaletteCrossfade = true
      }
    }
  }

  private func applyArtworkAsync(for key: String?) async {
    guard let key else {
      backdropImage = nil
      activeKey = nil
      palette = .fallback
      onPaletteExtracted?(
        PlayerExtractedPalette.fallback.titleTint,
        PlayerExtractedPalette.fallback.subtitleTint
      )
      return
    }

    let artworkStore = library.artwork
    let result = await Task.detached(priority: .userInitiated) { () -> (PlayerExtractedPalette, NSImage?) in
      guard let loaded = await MainActor.run(body: { artworkStore.image(forKey: key) }) else {
        return (.fallback, nil)
      }
      let extracted = PlayerPaletteCache.palette(forKey: key, artwork: loaded)
      let image = PlayerPaletteCache.blurredBackdropImage(forKey: key, artwork: loaded, radius: 28)
      return (extracted, image)
    }.value

    guard !Task.isCancelled else { return }
    palette = result.0
    backdropImage = result.1
    activeKey = key
    onPaletteExtracted?(result.0.titleTint, result.0.subtitleTint)
  }
}

private extension PlayerPage {
  var volumeButton: some View {
    let effectiveVolume = Double(player.isMuted ? 0 : min(max(player.volume, 0), 1))
    let iconName: String = {
      if player.isMuted || effectiveVolume <= 0.001 { return "speaker.slash.fill" }
      if effectiveVolume < 0.34 { return "speaker.wave.1.fill" }
      if effectiveVolume < 0.67 { return "speaker.wave.2.fill" }
      return "speaker.wave.3.fill"
    }()

    return Button {
      withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.84)) {
        isVolumeExpanded = true
      }
    } label: {
      Image(systemName: iconName)
        .font(.title2)
        .foregroundStyle(titleColor.opacity(0.88))
        .frame(width: 36, height: 36)
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .help(L10n.tr("Volume"))
    .accessibilityLabel(L10n.tr("Volume"))
  }
}

private struct FullPlayerVolumePill: View {
  let volume: Float
  let isMuted: Bool
  let tintColor: Color
  let onToggleMute: () -> Void
  let onChangeVolume: (Double) -> Void
  let onDismiss: () -> Void

  @State private var isHovered = false
  @State private var isDragging = false
  @State private var dragFraction: Double = 0
  @State private var dismissTask: Task<Void, Never>?

  private var effectiveVolume: Double {
    isDragging ? min(max(dragFraction, 0), 1) : Double(isMuted ? 0 : min(max(volume, 0), 1))
  }

  private var speakerIcon: String {
    if isMuted || effectiveVolume <= 0.001 { return "speaker.slash.fill" }
    if effectiveVolume < 0.34 { return "speaker.wave.1.fill" }
    if effectiveVolume < 0.67 { return "speaker.wave.2.fill" }
    return "speaker.wave.3.fill"
  }

  var body: some View {
    let shape = Capsule()
    HStack(spacing: 6) {
      Button(action: onToggleMute) {
        Image(systemName: speakerIcon)
          .font(.system(size: 17, weight: .medium))
          .foregroundStyle(tintColor)
          .frame(width: 28, height: 28)
          .contentShape(Circle())
      }
      .buttonStyle(.plain)
      .help(isMuted ? L10n.tr("Unmute") : L10n.tr("Mute"))

      GeometryReader { geo in
        let width = max(geo.size.width, 1)
        let trackHeight: CGFloat = isDragging ? 6 : 4
        ZStack(alignment: .leading) {
          Capsule().fill(tintColor.opacity(0.22)).frame(height: trackHeight)
          Capsule().fill(tintColor.opacity(0.92)).frame(
            width: width * effectiveVolume, height: trackHeight)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .gesture(
          DragGesture(minimumDistance: 0)
            .onChanged { g in
              dismissTask?.cancel()
              isDragging = true
              let f = min(max(g.location.x / width, 0), 1)
              dragFraction = f
              onChangeVolume(f)
            }
            .onEnded { g in
              let f = min(max(g.location.x / width, 0), 1)
              dragFraction = f
              onChangeVolume(f)
              isDragging = false
              if !isHovered { scheduleDismiss() }
            }
        )
      }
      .frame(width: 68, height: 24)
    }
    .padding(.leading, 6)
    .padding(.trailing, 10)
    .frame(height: 36)
    .background(shape.fill(.ultraThinMaterial).opacity(0.45))
    .background(shape.fill(Color.white.opacity(0.12)))
    .overlay(shape.strokeBorder(tintColor.opacity(0.18), lineWidth: 0.6))
    .onHover { hovering in
      isHovered = hovering
      if hovering { dismissTask?.cancel() } else if !isDragging { scheduleDismiss() }
    }
    .onAppear { scheduleDismiss(delay: 1.4) }
    .onDisappear { dismissTask?.cancel() }
  }

  private func scheduleDismiss(delay: TimeInterval = 0.45) {
    dismissTask?.cancel()
    dismissTask = Task {
      try? await Task.sleep(for: .seconds(delay))
      guard !Task.isCancelled, !isHovered, !isDragging else { return }
      await MainActor.run { onDismiss() }
    }
  }
}

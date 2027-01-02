import AppKit
import SwiftUI

func formatTime(_ time: TimeInterval) -> String {
  guard time.isFinite, time > 0 else { return "0:00" }
  let total = Int(time.rounded(.down))
  let (hours, minutes, seconds) = (total / 3600, (total % 3600) / 60, total % 60)
  return hours > 0
    ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
    : String(format: "%d:%02d", minutes, seconds)
}

private enum RootPlatformColors {
  static var defaultWindowBackground: Color {
    Color(nsColor: .windowBackgroundColor)
  }
}

private struct RootPlayerSheetPresentationModifier: ViewModifier {
  func body(content: Content) -> some View {
    content
  }
}

private struct WithoutAnimationModifier: ViewModifier {
  let disabled: Bool

  func body(content: Content) -> some View {
    content.transaction { transaction in
      if disabled {
        transaction.animation = nil
        transaction.disablesAnimations = true
      }
    }
  }
}

private struct SuppressPlayerTransitionOnPeerModifier: ViewModifier {
  let isPlayerTransitionActive: Bool

  func body(content: Content) -> some View {
    content.transaction { transaction in
      if isPlayerTransitionActive {
        transaction.animation = nil
        transaction.disablesAnimations = true
      }
    }
  }
}

private struct WindowAccessor: NSViewRepresentable {
  let onWindow: (NSWindow?) -> Void

  func makeNSView(context: Context) -> NSView {
    let view = NSView()
    DispatchQueue.main.async {
      onWindow(view.window)
    }
    return view
  }

  func updateNSView(_ nsView: NSView, context: Context) {
    let currentWindow = nsView.window
    if context.coordinator.lastWindow !== currentWindow {
      context.coordinator.lastWindow = currentWindow
      DispatchQueue.main.async {
        onWindow(currentWindow)
      }
    }
  }

  func makeCoordinator() -> Coordinator {
    Coordinator()
  }

  final class Coordinator {
    weak var lastWindow: NSWindow?
  }
}

private enum TitlebarSeparatorHider {
  private static var lastAppliedSignatureByWindow: [ObjectIdentifier: Int] = [:]

  static func hideSeparators(in window: NSWindow?) {
    guard let window else { return }
    let key = ObjectIdentifier(window)
    let isFullScreen = window.styleMask.contains(.fullScreen)
    let signature = hashWindowChromeSignature(window: window, isFullScreen: isFullScreen)

    window.titlebarSeparatorStyle = .none

    var roots: [NSView] = []
    if let contentSuperview = window.contentView?.superview {
      roots.append(contentSuperview)
    } else if let contentView = window.contentView {
      roots.append(contentView)
    }

    for root in roots {
      walkSubviews(of: root)
    }
    lastAppliedSignatureByWindow[key] = signature
  }

  private static func hashWindowChromeSignature(window: NSWindow, isFullScreen: Bool) -> Int {
    var hasher = Hasher()
    hasher.combine(isFullScreen)
    hasher.combine(window.toolbar?.isVisible ?? false)
    if let subviews = window.contentView?.superview?.subviews {
      hasher.combine(subviews.count)
    }
    return hasher.finalize()
  }

  private static func walkSubviews(of view: NSView) {
    for subview in view.subviews {
      let className = NSStringFromClass(type(of: subview))
      let isSeparatorClass = className.contains("Separator")
      let isThinHorizontalLine =
        subview.bounds.height > 0
        && subview.bounds.height <= 1.5
        && subview.bounds.width > 40
        && subview.frame.minY < 140

      if isSeparatorClass || isThinHorizontalLine {
        if !subview.isHidden { subview.isHidden = true }
        if subview.alphaValue != 0 { subview.alphaValue = 0 }
      }
      walkSubviews(of: subview)
    }
  }

  static func refreshSplitCursorRects(in window: NSWindow?) {
    guard let window else { return }
    let targetWindow = window
    DispatchQueue.main.async {
      guard let contentView = targetWindow.contentView else { return }
      targetWindow.invalidateCursorRects(for: contentView)
      refreshSplitViews(in: contentView)
    }
  }

  private static func refreshSplitViews(in view: NSView) {
    if let splitView = view as? NSSplitView {
      splitView.window?.invalidateCursorRects(for: splitView)
      splitView.needsDisplay = true
    }
    for subview in view.subviews {
      refreshSplitViews(in: subview)
    }
  }
}

private final class HiddenChromeRecord {
  weak var view: NSView?
  let wasHidden: Bool
  let previousAlpha: CGFloat

  init(view: NSView, wasHidden: Bool, previousAlpha: CGFloat) {
    self.view = view
    self.wasHidden = wasHidden
    self.previousAlpha = previousAlpha
  }
}

private enum ToolbarItemsVisibilityController {
  private static var recordsByWindow: [ObjectIdentifier: [HiddenChromeRecord]] = [:]
  private static var hiddenStateByWindow: [ObjectIdentifier: Bool] = [:]

  static func setItemsHidden(_ hidden: Bool, in window: NSWindow?) {
    guard let window else { return }
    let key = ObjectIdentifier(window)

    if hiddenStateByWindow[key] == hidden {
      if hidden {
        sweepNewItems(in: window, key: key)
      }
      return
    }

    if !hidden {
      hiddenStateByWindow[key] = false
      restore(for: window, key: key)
      return
    }

    hiddenStateByWindow[key] = true
    sweepNewItems(in: window, key: key)
  }

  private static func sweepNewItems(in window: NSWindow, key: ObjectIdentifier) {
    guard let containerView = window.contentView?.superview else { return }
    let trafficButtons: Set<ObjectIdentifier> = Set(
      [.closeButton, .miniaturizeButton, .zoomButton].compactMap { type in
        window.standardWindowButton(type).map { ObjectIdentifier($0) }
      }
    )

    var records = recordsByWindow[key] ?? []
    var existingIDs = Set(records.compactMap { $0.view.map(ObjectIdentifier.init) })

    func hideView(_ view: NSView) {
      let id = ObjectIdentifier(view)
      if !existingIDs.contains(id) {
        existingIDs.insert(id)
        records.append(
          HiddenChromeRecord(
            view: view,
            wasHidden: view.isHidden,
            previousAlpha: view.alphaValue
          )
        )
      }
      if view.alphaValue != 0 { view.alphaValue = 0 }
      if !view.isHidden { view.isHidden = true }
    }

    func containsTrafficLight(_ view: NSView) -> Bool {
      let id = ObjectIdentifier(view)
      if trafficButtons.contains(id) { return true }
      let cls = NSStringFromClass(type(of: view))
      if cls.contains("WindowButton") { return true }
      return view.subviews.contains(where: containsTrafficLight)
    }

    func isBackgroundLayer(_ view: NSView, className: String, window: NSWindow) -> Bool {
      if className.contains("TitlebarContainer")
        || className.contains("TitlebarBackground")
        || className.contains("ThemeFrame")
        || className.contains("VisualEffect")
        || className.contains("Backdrop")
      {
        return true
      }
      if view.bounds.width >= window.frame.width - 24 && view.bounds.height <= 96 {
        return true
      }
      return false
    }

    func walk(_ view: NSView) {
      for subview in view.subviews {
        if subview === window.contentView { continue }
        let className = NSStringFromClass(type(of: subview))

        if containsTrafficLight(subview) {
          walk(subview)
          continue
        }

        if isBackgroundLayer(subview, className: className, window: window) {
          walk(subview)
          continue
        }

        if (className.contains("ToolbarItemViewer")
          || className.contains("ToolbarButton")
          || className.contains("NSTextField")
          || className.contains("TitlebarTextField")
          || className.contains("Label")
          || className.contains("Glass")
          || className.contains("Platter")
          || className.contains("Pill"))
          && subview.bounds.height > 0
          && subview.bounds.height < 90
        {
          hideView(subview)
          continue
        }

        walk(subview)
      }
    }

    walk(containerView)
    recordsByWindow[key] = records
  }

  private static func restore(for window: NSWindow, key: ObjectIdentifier) {
    guard let records = recordsByWindow.removeValue(forKey: key) else { return }
    for record in records {
      guard let view = record.view else { continue }
      view.isHidden = record.wasHidden
      view.alphaValue = record.previousAlpha
    }
  }
}

private final class FullscreenChromeState {
  var toolbarWasVisible: Bool?
  var titleVisibility: NSWindow.TitleVisibility?
  var titlebarAppearsTransparent: Bool?
}

private enum FullscreenToolbarController {
  private static var states: [ObjectIdentifier: FullscreenChromeState] = [:]

  static func apply(hideToolbar: Bool, in window: NSWindow?) {
    guard let window else { return }
    let isFullScreen = window.styleMask.contains(.fullScreen)
    let shouldHide = hideToolbar && isFullScreen
    let key = ObjectIdentifier(window)

    if shouldHide {
      let state = states[key] ?? FullscreenChromeState()
      if state.toolbarWasVisible == nil, let toolbar = window.toolbar {
        state.toolbarWasVisible = toolbar.isVisible
      }
      if state.titleVisibility == nil {
        state.titleVisibility = window.titleVisibility
      }
      if state.titlebarAppearsTransparent == nil {
        state.titlebarAppearsTransparent = window.titlebarAppearsTransparent
      }
      states[key] = state

      if window.titleVisibility != .hidden {
        window.titleVisibility = .hidden
      }
      if !window.titlebarAppearsTransparent {
        window.titlebarAppearsTransparent = true
      }
      if let toolbar = window.toolbar, toolbar.isVisible {
        toolbar.isVisible = false
      }
    } else {
      restore(for: window, key: key)
    }
  }

  private static func setStandardButtonsHidden(_ hidden: Bool, in window: NSWindow) {
    for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
      if let btn = window.standardWindowButton(type), btn.isHidden != hidden {
        btn.isHidden = hidden
      }
    }
  }

  private static func restore(for window: NSWindow, key: ObjectIdentifier) {
    setStandardButtonsHidden(false, in: window)
    guard let state = states.removeValue(forKey: key) else { return }
    if let titleVisibility = state.titleVisibility, window.titleVisibility != titleVisibility {
      window.titleVisibility = titleVisibility
    }
    if let transparent = state.titlebarAppearsTransparent,
      window.titlebarAppearsTransparent != transparent
    {
      window.titlebarAppearsTransparent = transparent
    }
    if let toolbar = window.toolbar, let wasVisible = state.toolbarWasVisible,
      toolbar.isVisible != wasVisible
    {
      toolbar.isVisible = wasVisible
    }
  }
}

private struct ForceHideTitlebarSeparatorModifier: ViewModifier {
  let overlayVisible: Bool
  let transitionActive: Bool

  @State private var hostWindow: NSWindow?
  @State private var pendingSyncTask: Task<Void, Never>?

  func body(content: Content) -> some View {
    content
      .background {
        WindowAccessor { window in
          guard let window, window !== hostWindow else { return }
          if overlayVisible {
            ToolbarItemsVisibilityController.setItemsHidden(false, in: hostWindow)
          }
          hostWindow = window
          syncChrome(overlayVisible: overlayVisible, transitionActive: transitionActive, delayMs: 0)
        }
      }
      .onAppear {
        syncChrome(overlayVisible: overlayVisible, transitionActive: transitionActive, delayMs: 0)
      }
      .onDisappear {
        pendingSyncTask?.cancel()
        let target = hostWindow ?? NSApp.keyWindow ?? NSApp.mainWindow
        ToolbarItemsVisibilityController.setItemsHidden(false, in: target)
        FullscreenToolbarController.apply(hideToolbar: false, in: target)
      }
      .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification))
    { note in
      if let window = note.object as? NSWindow, hostWindow == nil || window === hostWindow {
        syncChrome(overlayVisible: overlayVisible, transitionActive: transitionActive, delayMs: 0)
      }
    }
      .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification))
    { note in
      if let window = note.object as? NSWindow, hostWindow == nil || window === hostWindow {
        syncChrome(overlayVisible: overlayVisible, transitionActive: transitionActive, delayMs: 0)
      }
    }
      .onChange(of: overlayVisible) { _, isVisible in
        let target = hostWindow ?? NSApp.keyWindow ?? NSApp.mainWindow
        if isVisible {
          TitlebarSeparatorHider.hideSeparators(in: target)
          ToolbarItemsVisibilityController.setItemsHidden(true, in: target)
          syncChrome(overlayVisible: true, transitionActive: transitionActive, delayMs: 320)
        } else {
          syncChrome(overlayVisible: false, transitionActive: transitionActive, delayMs: 260)
        }
      }
      .onChange(of: transitionActive) { _, isActive in
        if !isActive {
          let target = hostWindow ?? NSApp.keyWindow ?? NSApp.mainWindow
          syncChrome(overlayVisible: overlayVisible, transitionActive: false, delayMs: 0)
          TitlebarSeparatorHider.refreshSplitCursorRects(in: target)
        }
      }
  }

  private func syncChrome(overlayVisible: Bool, transitionActive: Bool, delayMs: UInt64) {
    pendingSyncTask?.cancel()
    let target = hostWindow ?? NSApp.keyWindow ?? NSApp.mainWindow
    guard let target else { return }

    if delayMs == 0 {
      TitlebarSeparatorHider.hideSeparators(in: target)
      if overlayVisible {
        ToolbarItemsVisibilityController.setItemsHidden(true, in: target)
      } else if !transitionActive {
        ToolbarItemsVisibilityController.setItemsHidden(false, in: target)
      }
      FullscreenToolbarController.apply(hideToolbar: overlayVisible, in: target)
      if !transitionActive {
        TitlebarSeparatorHider.refreshSplitCursorRects(in: target)
      }
      return
    }

    pendingSyncTask = Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(delayMs))
      guard !Task.isCancelled else { return }
      let latestTarget = hostWindow ?? NSApp.keyWindow ?? NSApp.mainWindow
      guard let latestTarget else { return }
      TitlebarSeparatorHider.hideSeparators(in: latestTarget)
      ToolbarItemsVisibilityController.setItemsHidden(overlayVisible, in: latestTarget)
      FullscreenToolbarController.apply(hideToolbar: overlayVisible, in: latestTarget)
      if !transitionActive {
        TitlebarSeparatorHider.refreshSplitCursorRects(in: latestTarget)
      }
    }
  }
}

enum NowPlayingTransitionStyle: String, CaseIterable, Identifiable {
  case crossfade
  case slideVertical
  case bottomZoom

  static let storageKey = "nowPlayingTransitionStyle"

  var id: String { rawValue }

  var title: String {
    switch self {
    case .crossfade:
      return L10n.tr("Fade")
    case .slideVertical:
      return L10n.tr("Slide")
    case .bottomZoom:
      return L10n.tr("Zoom")
    }
  }
}

struct RootView: View {
  @Environment(PlayerController.self) private var player
  @Environment(LibraryStore.self) private var library
  @Environment(QueueStore.self) private var queues
  @Environment(PlayHistoryStore.self) private var history
  @Environment(\.appNavigation) private var navigation
  @Environment(\.lyricsStore) private var lyricsStore
  @Environment(\.languageManager) private var languageManager
  @Environment(\.themeManager) private var themeManager
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @AppStorage(NowPlayingTransitionStyle.storageKey) private var nowPlayingTransitionRaw =
    NowPlayingTransitionStyle.crossfade.rawValue
  @State private var localShowPlayer: Bool
  @State private var isPlayerOverlayVisible: Bool
  @State private var isFullPlayerAnimatingIn: Bool
  @State private var isPlayerDismissing: Bool = false
  @State private var didApplyInitialPlayerState = false
  @State private var showCompactLyrics = false
  @State private var previousNonQueueTab: AppTab? = nil
  @State private var isPlayerTransitionActive = false
  @State private var transitionGeneration: UInt64 = 0
  @State private var transitionResetTask: Task<Void, Never>?
  @State private var presentAnimationTask: Task<Void, Never>?
  @State private var activeLayout: AppLayout
  @State private var lastTrackedWidth: CGFloat = 0
  @State private var overlayHeight: CGFloat = 0
  @State private var transitionTravelHeight: CGFloat = 600
  @State private var zoomContentScale: CGFloat = 1.0
  @State private var zoomContentOffsetY: CGFloat = 0
  @State private var zoomContentOpacity: Double = 1.0
  private let fixedLayout: AppLayout?
  private let initialShowPlayer: Bool

  init(showPlayer: Bool = false, layout: AppLayout? = nil) {
    _localShowPlayer = State(initialValue: showPlayer)
    _isPlayerOverlayVisible = State(initialValue: showPlayer)
    _isFullPlayerAnimatingIn = State(initialValue: showPlayer)
    _isPlayerDismissing = State(initialValue: false)
    initialShowPlayer = showPlayer
    fixedLayout = layout
    _activeLayout = State(initialValue: layout ?? .sidebar)
  }

  private var transitionStyle: NowPlayingTransitionStyle {
    NowPlayingTransitionStyle(rawValue: nowPlayingTransitionRaw) ?? .crossfade
  }

  private var fullPlayerContentTransition: AnyTransition {
    if reduceMotion {
      return .opacity
    }
    return .asymmetric(
      insertion: .scale(scale: 0.94, anchor: .center)
        .combined(with: .opacity),
      removal: .scale(scale: 0.96, anchor: .center)
        .combined(with: .opacity)
    )
  }

  private var playerTransition: AnyTransition {
    if reduceMotion {
      return .opacity
    }
    switch transitionStyle {
    case .crossfade:
      return .opacity
    case .slideVertical:
      return .move(edge: .bottom)
    case .bottomZoom:
      return .asymmetric(
        insertion: .scale(scale: 0.92, anchor: .bottom)
          .combined(with: .offset(y: 28))
          .combined(with: .opacity),
        removal: .scale(scale: 0.95, anchor: .bottom)
          .combined(with: .offset(y: 24))
          .combined(with: .opacity)
      )
    }
  }

  private func setPlayerPresented(_ presented: Bool) {
    transitionGeneration &+= 1
    let generation = transitionGeneration

    transitionResetTask?.cancel()
    presentAnimationTask?.cancel()

    let currentTravel = max(overlayHeight, transitionTravelHeight, 600)
    transitionTravelHeight = currentTravel

    var peerTx = Transaction()
    peerTx.animation = nil
    peerTx.disablesAnimations = true
    withTransaction(peerTx) {
      isPlayerTransitionActive = true
      if presented {
        showCompactLyrics = false
        isPlayerDismissing = false
      } else {
        isPlayerDismissing = true
      }
      localShowPlayer = presented
      navigation.showPlayer = presented
    }

    let style = transitionStyle
    if presented {
      if style == .bottomZoom && !reduceMotion {
        var prepTx = Transaction()
        prepTx.animation = nil
        prepTx.disablesAnimations = true
        withTransaction(prepTx) {
          zoomContentScale = 0.88
          zoomContentOffsetY = 26
          zoomContentOpacity = 0.0
          isPlayerOverlayVisible = true
          isFullPlayerAnimatingIn = true
        }
        withAnimation(.timingCurve(0.32, 0.0, 0.24, 1.0, duration: 0.22)) {
          zoomContentScale = 1.0
          zoomContentOffsetY = 0
          zoomContentOpacity = 1.0
        }
      } else {
        let enterAnim: Animation =
          reduceMotion
          ? .easeOut(duration: 0.18)
          : (style == .slideVertical
            ? (TimbreMotion.playerPresentation(reduceMotion: reduceMotion)
              ?? .spring(response: 0.28, dampingFraction: 0.92))
            : .easeInOut(duration: 0.28))
        withAnimation(enterAnim) {
          zoomContentScale = 1.0
          zoomContentOffsetY = 0
          zoomContentOpacity = 1.0
          isPlayerOverlayVisible = true
          isFullPlayerAnimatingIn = true
        }
      }
    } else {
      if style == .bottomZoom && !reduceMotion {
        withAnimation(.timingCurve(0.32, 0.0, 0.24, 1.0, duration: 0.22)) {
          zoomContentScale = 0.88
          zoomContentOffsetY = 26
          zoomContentOpacity = 0.0
        }
        presentAnimationTask = Task { @MainActor in
          try? await Task.sleep(for: .milliseconds(220))
          guard !Task.isCancelled, generation == transitionGeneration else { return }
          var hideTx = Transaction()
          hideTx.animation = nil
          hideTx.disablesAnimations = true
          withTransaction(hideTx) {
            isPlayerOverlayVisible = false
            isFullPlayerAnimatingIn = false
          }
        }
      } else {
        let exitAnim: Animation =
          reduceMotion
          ? .easeInOut(duration: 0.18)
          : (style == .slideVertical
            ? .timingCurve(0.32, 0.0, 0.22, 1.0, duration: 0.28)
            : .easeInOut(duration: 0.26))
        withAnimation(exitAnim) {
          zoomContentScale = 1.0
          zoomContentOffsetY = 0
          zoomContentOpacity = 1.0
          isPlayerOverlayVisible = false
          isFullPlayerAnimatingIn = false
        }
      }
    }

    transitionResetTask = Task { @MainActor in
      let resetMs: UInt64 =
        presented
        ? (style == .slideVertical ? 360 : (style == .bottomZoom ? 460 : 320))
        : (style == .slideVertical ? 330 : (style == .bottomZoom ? 260 : 300))
      try? await Task.sleep(for: .milliseconds(resetMs))
      guard !Task.isCancelled, generation == transitionGeneration else { return }
      var resetTx = Transaction()
      resetTx.animation = nil
      resetTx.disablesAnimations = true
      withTransaction(resetTx) {
        isPlayerTransitionActive = false
        isPlayerDismissing = false
      }
      TitlebarSeparatorHider.refreshSplitCursorRects(in: NSApp.keyWindow ?? NSApp.mainWindow)
    }
  }

  private func prewarmCurrentArtworkBackdrop() {
    guard let key = player.currentTrack?.artworkKey else { return }
    if PlayerPaletteCache.cachedBlurredBackdropOnly(forKey: key) != nil,
      PlayerPaletteCache.cachedPaletteOnly(forKey: key) != nil
    {
      return
    }
    let artworkStore = library.artwork
    Task.detached(priority: .utility) {
      let img = await MainActor.run { artworkStore.image(forKey: key) }
      PlayerPaletteCache.prewarm(forKey: key, artwork: img, radius: 28)
    }
  }

  private func presentInWindowPlayer() {
    prewarmCurrentArtworkBackdrop()
    setPlayerPresented(true)
  }

  private func dismissInWindowPlayer() {
    setPlayerPresented(false)
  }

  private func syncResolvedLayout(for size: CGSize) {
    if size.height.isFinite, size.height > 0, !isPlayerTransitionActive {
      overlayHeight = size.height
    }
    guard fixedLayout == nil else {
      activeLayout = fixedLayout ?? .sidebar
      return
    }
    let width = size.width
    guard width.isFinite, width > 0 else { return }
    if lastTrackedWidth == 0 || abs(width - lastTrackedWidth) > 2.0 {
      lastTrackedWidth = width
      let resolved = AppLayout.resolve(width: width)
      if resolved != activeLayout {
        activeLayout = resolved
      }
    }
  }

  var body: some View {
    @Bindable var player = player
    let layout = fixedLayout ?? activeLayout
    let inWindowPlayer = AppLayout.usesInWindowPlayer(for: layout)
    let isInWindowPlayerActive = inWindowPlayer && isPlayerOverlayVisible
    let showingCompactLyricsOverlay = layout == .compact && showCompactLyrics && !localShowPlayer

    ZStack {
      if layout == .compact {
        ThemeBackdropView()
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .modifier(WithoutAnimationModifier(disabled: true))
          .modifier(
            SuppressPlayerTransitionOnPeerModifier(
              isPlayerTransitionActive: isPlayerTransitionActive)
          )
          .animation(nil, value: isPlayerOverlayVisible)
      }

      Group {
        switch layout {
        case .compact:
          tabs
        case .sidebar:
          let activeSidebarSelection = navigation.sidebarSelection ?? .queues
          let initialInspectorPresented =
            navigation.sidePanel != nil
            && !(activeSidebarSelection == .queues && navigation.sidePanel == .queue)
          SidebarRootView(
            initialInspectorPresented: initialInspectorPresented,
            isPlayerTransitionActive: isPlayerTransitionActive
          ) {
            presentInWindowPlayer()
          }
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .modifier(WithoutAnimationModifier(disabled: isPlayerTransitionActive))
      .modifier(
        SuppressPlayerTransitionOnPeerModifier(isPlayerTransitionActive: isPlayerTransitionActive)
      )
      .animation(nil, value: isPlayerOverlayVisible)
      .animation(nil, value: isPlayerTransitionActive)
      .allowsHitTesting(!showingCompactLyricsOverlay && !isInWindowPlayerActive)
      .accessibilityHidden(showingCompactLyricsOverlay || isInWindowPlayerActive)

      if showingCompactLyricsOverlay {
        compactLyricsOverlay {
          withAnimation(TimbreMotion.viewSwitch(reduceMotion: reduceMotion)) {
            showCompactLyrics = false
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .transition(.opacity.combined(with: .scale(scale: reduceMotion ? 1.0 : 0.985)))
        .zIndex(1)
      }

      if isInWindowPlayerActive {
        let isZoomMode = transitionStyle == .bottomZoom && !reduceMotion
        ZStack {
          if !isZoomMode {
            Color(red: 0.10, green: 0.08, blue: 0.14)
              .ignoresSafeArea()
              .transition(.opacity)
          }

          fullPlayerView(isTransitioning: isPlayerTransitionActive) {
            dismissInWindowPlayer()
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .ignoresSafeArea()
          .overlay(alignment: .bottomTrailing) {
            if fixedLayout == .sidebar || activeLayout == .sidebar {
              RootSidePaneCapsuleHost(
                isTransitioning: isPlayerTransitionActive,
                onClose: { dismissInWindowPlayer() }
              )
              .padding(.trailing, 24)
              .padding(.bottom, 24)
              .ignoresSafeArea(.container, edges: .bottom)
            }
          }
          .scaleEffect(isZoomMode ? zoomContentScale : 1.0, anchor: .bottom)
          .offset(y: isZoomMode ? zoomContentOffsetY : 0)
          .opacity(isZoomMode ? zoomContentOpacity : 1.0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .transition(isZoomMode ? .identity : playerTransition)
        .allowsHitTesting(localShowPlayer)
        .zIndex(2)
      }

      let toastPadding: CGFloat =
        layout == .sidebar
        ? 96
        : (player.currentTrack == nil ? 64 : 124)
      ToastOverlayView(bottomPadding: toastPadding)
        .modifier(WithoutAnimationModifier(disabled: true))
        .modifier(
          SuppressPlayerTransitionOnPeerModifier(isPlayerTransitionActive: isPlayerTransitionActive)
        )
        .animation(nil, value: isPlayerOverlayVisible)
        .zIndex(3)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .ignoresSafeArea()
    .modifier(
      ForceHideTitlebarSeparatorModifier(
        overlayVisible: isInWindowPlayerActive,
        transitionActive: isPlayerTransitionActive
      )
    )
    .background {
      if fixedLayout == nil {
        GeometryReader { proxy in
          Color.clear
            .onAppear {
              syncResolvedLayout(for: proxy.size)
            }
            .onChange(of: proxy.size) { _, newSize in
              syncResolvedLayout(for: newSize)
            }
        }
      }
    }
    .animation(TimbreMotion.viewSwitch(reduceMotion: reduceMotion), value: showCompactLyrics)
    .animation(
      TimbreMotion.panelToggle(reduceMotion: reduceMotion), value: navigation.showCommandPalette
    )
    .onChange(of: layout) { _, newLayout in
      if newLayout == .sidebar && showCompactLyrics {
        showCompactLyrics = false
        navigation.sidePanel = .lyrics
      }
      TitlebarSeparatorHider.refreshSplitCursorRects(in: NSApp.keyWindow ?? NSApp.mainWindow)
    }
    .sheet(isPresented: playerShown(when: !inWindowPlayer)) {
      fullPlayerView(isTransitioning: false)
        .modifier(RootPlayerSheetPresentationModifier())
    }
    .applyTheme(themeManager)
    .onAppear {
      if !didApplyInitialPlayerState {
        didApplyInitialPlayerState = true
        if initialShowPlayer {
          localShowPlayer = true
          isPlayerOverlayVisible = true
          isFullPlayerAnimatingIn = true
          zoomContentScale = 1.0
          zoomContentOffsetY = 0
          zoomContentOpacity = 1.0
          navigation.showPlayer = true
        }
      }
    }
    .onChange(of: player.currentTrack?.artworkKey) { _, _ in
      prewarmCurrentArtworkBackdrop()
    }
    .onChange(of: navigation.showPlayer) { _, newValue in
      if newValue {
        showCompactLyrics = false
        prewarmCurrentArtworkBackdrop()
      }
      if newValue != localShowPlayer {
        setPlayerPresented(newValue)
      }
    }
    .modifier(NewPlaylistAlert())
    .modifier(SongInfoHostModifier())
    .modifier(DeleteConfirmHostModifier())
    .alert(
      L10n.tr("Playback Problem"),
      isPresented: Binding(
        get: { player.errorMessage != nil }, set: { if !$0 { player.errorMessage = nil } })
    ) {
      Button(L10n.tr("OK"), role: .cancel) {}
    } message: {
      Text(player.errorMessage ?? "")
    }
  }

  @ViewBuilder
  private var tabs: some View {
    macCompactTabs
  }

  private var macCompactTabs: some View {
    @Bindable var navigation = navigation
    return VStack(spacing: 0) {
      MacCompactTabBar(
        selectedTab: Binding(
          get: { navigation.selectedTab },
          set: { newTab in
            showCompactLyrics = false
            previousNonQueueTab = nil
            if newTab != navigation.selectedTab,
              navigation.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            {
              navigation.isSearchPresented = false
            }
            navigation.selectedTab = newTab
          }
        ),
        onReselect: handleTabReselect
      )

      macActiveTabContent
        .frame(maxWidth: .infinity, maxHeight: .infinity)

      if player.currentTrack != nil {
        Divider().opacity(0.35)
        miniPlayer(isGlassAccessory: false)
          .background {
            ThemeBackdropView(role: .playerBar)
          }
      }
    }
    .background {
      if !themeManager.hasCustomBackdrop {
        RootPlatformColors.defaultWindowBackground
      }
    }
  }

  @ViewBuilder
  private var macActiveTabContent: some View {
    @Bindable var navigation = navigation
    switch navigation.selectedTab {
    case .folders:
      EmptyView()
    case .library:
      NavigationStack(path: $navigation.libraryPath) {
        LibraryView()
          .background { ThemeBackdropView() }
      }
    case .queues:
      NavigationStack {
        QueuesView()
          .background { ThemeBackdropView() }
      }
    case .stats:
      NavigationStack {
        StatsView()
          .background { ThemeBackdropView() }
      }
    }
  }

  private func handleTabReselect(_ tab: AppTab) {
    showCompactLyrics = false
    switch tab {
    case .library:
      if !navigation.libraryPath.isEmpty {
        navigation.libraryPath = NavigationPath()
      }
    case .folders, .queues, .stats:
      break
    }
  }

  private func playerShown(when active: Bool) -> Binding<Bool> {
    Binding(
      get: { localShowPlayer && active },
      set: { newValue in
        guard active else { return }
        localShowPlayer = newValue
        navigation.showPlayer = newValue
      }
    )
  }

  private func fullPlayerView(isTransitioning: Bool, onClose: (() -> Void)? = nil) -> some View {
    let artworkKey = player.currentTrack?.artworkKey
    let initialArtwork: NSImage? = artworkKey.flatMap { key in
      PlayerPaletteCache.cachedBlurredBackdropOnly(forKey: key)
        ?? library.artwork.cachedImageOnly(forKey: key)
    }
    let initialPalette = PlayerPaletteCache.cachedPaletteOnly(forKey: artworkKey) ?? .fallback

    return FullPlayerView(
      initialArtwork: initialArtwork,
      initialArtworkKey: artworkKey,
      initialPalette: initialPalette,
      isTransitioning: isTransitioning,
      onClose: onClose
    )
    .environment(player)
    .environment(library)
    .environment(queues)
    .environment(history)
    .environment(\.appNavigation, navigation)
    .environment(\.lyricsStore, lyricsStore)
    .environment(\.languageManager, languageManager)
    .environment(\.locale, languageManager.effectiveLocale)
    .applyTheme(themeManager)
  }

  private func compactLyricsOverlay(onDone: @escaping () -> Void) -> some View {
    LyricsView(isOverlay: true, onDone: onDone)
      .environment(player)
      .environment(library)
      .environment(queues)
      .environment(history)
      .environment(\.appNavigation, navigation)
      .environment(\.lyricsStore, lyricsStore)
      .environment(\.languageManager, languageManager)
      .environment(\.locale, languageManager.effectiveLocale)
      .applyTheme(themeManager)
  }

  private func miniPlayer(isGlassAccessory: Bool) -> some View {
    let open = {
      presentInWindowPlayer()
    }
    let toggleLyrics = {
      withAnimation(TimbreMotion.viewSwitch(reduceMotion: reduceMotion)) {
        showCompactLyrics.toggle()
      }
    }
    let toggleQueue = {
      withAnimation(TimbreMotion.viewSwitch(reduceMotion: reduceMotion)) {
        showCompactLyrics = false
        if navigation.selectedTab != .queues {
          previousNonQueueTab = navigation.selectedTab
          navigation.selectedTab = .queues
        } else if let prev = previousNonQueueTab {
          navigation.selectedTab = prev
          previousNonQueueTab = nil
        }
      }
    }
    return MiniPlayerView(
      isGlassAccessory: isGlassAccessory,
      isLyricsActive: showCompactLyrics,
      onLyrics: toggleLyrics,
      isQueueActive: !showCompactLyrics && navigation.selectedTab == .queues,
      onQueue: toggleQueue,
      onOpen: open
    )
  }
}

extension AppTab {
  @MainActor
  fileprivate var localizedTitle: String {
    switch self {
    case .folders: L10n.tr("Folders")
    case .library: L10n.tr("Library")
    case .queues: L10n.tr("Queues")
    case .stats: L10n.tr("Stats")
    }
  }

  fileprivate var systemImage: String {
    switch self {
    case .folders: "folder"
    case .library: "music.note.list"
    case .queues: "list.bullet"
    case .stats: "chart.bar"
    }
  }
}

private struct MacCompactTabBar: View {
  @Binding var selectedTab: AppTab
  let onReselect: (AppTab) -> Void

  @Environment(\.themeManager) private var themeManager
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Namespace private var selectionNamespace
  @State private var hoveredTab: AppTab?
  @State private var containerWidth: CGFloat = 0

  private var isTightWidth: Bool {
    containerWidth > 0 && containerWidth < 420
  }

  var body: some View {
    HStack(spacing: 0) {
      Spacer(minLength: 0)
      pillSwitcher
      Spacer(minLength: 0)
    }
    .padding(.horizontal, isTightWidth ? 8 : 12)
    .padding(.top, 8)
    .padding(.bottom, 4)
    .onGeometryChange(for: CGFloat.self) {
      $0.size.width
    } action: { newWidth in
      containerWidth = newWidth
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("mac.compactTabBar")
  }

  @ViewBuilder
  private var pillSwitcher: some View {
    let tabsRow = HStack(spacing: isTightWidth ? 1 : 2) {
      ForEach(AppTab.allCases, id: \.self) { tab in
        tabButton(for: tab)
      }
    }
    .padding(3)

    if #available(macOS 26.0, *) {
      GlassEffectContainer(spacing: 4) {
        tabsRow
          .glassEffect(.regular.interactive(), in: Capsule())
      }
    } else {
      tabsRow
        .background {
          Capsule()
            .fill(.regularMaterial)
            .overlay {
              Capsule()
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
            }
            .allowsHitTesting(false)
        }
    }
  }

  private func tabButton(for tab: AppTab) -> some View {
    let isSelected = selectedTab == tab
    let isHovered = hoveredTab == tab
    let labelFont: Font =
      isTightWidth
      ? .footnote.weight(isSelected ? .semibold : .medium)
      : .subheadline.weight(isSelected ? .semibold : .medium)
    let iconFont: Font =
      isTightWidth
      ? .footnote.weight(isSelected ? .semibold : .regular)
      : .subheadline.weight(isSelected ? .semibold : .regular)
    return Button {
      if isSelected {
        onReselect(tab)
      } else {
        withAnimation(TimbreMotion.viewSwitch(reduceMotion: reduceMotion)) {
          selectedTab = tab
        }
      }
    } label: {
      HStack(spacing: isTightWidth ? 4 : 5) {
        Image(systemName: tab.systemImage)
          .font(iconFont)
          .foregroundStyle(isSelected ? themeManager.accentColor : .secondary)
          .fixedSize()
        Text(tab.localizedTitle)
          .font(labelFont)
          .foregroundStyle(isSelected ? .primary : .secondary)
          .lineLimit(1)
          .minimumScaleFactor(0.78)
      }
      .padding(.horizontal, isTightWidth ? 7 : 9)
      .padding(.vertical, 6)
      .background {
        if isSelected {
          selectedPillBackground
        } else if isHovered {
          Capsule()
            .fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05))
        }
      }
      .contentShape(Capsule())
    }
    .buttonStyle(
      MacCompactTabButtonStyle(
        isSelected: isSelected,
        accentColor: themeManager.accentColor,
        reduceMotion: reduceMotion
      )
    )
    .onHover { hovering in
      if hovering {
        hoveredTab = tab
      } else if hoveredTab == tab {
        hoveredTab = nil
      }
    }
    .animation(TimbreMotion.microInteraction(reduceMotion: reduceMotion), value: hoveredTab)
    .accessibilityLabel(tab.localizedTitle)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
    .accessibilityIdentifier("mac.compactTab.\(tab.rawValue)")
  }

  @ViewBuilder
  private var selectedPillBackground: some View {
    let thumbFill = Capsule()
      .fill(colorScheme == .dark ? Color.white.opacity(0.16) : Color.primary.opacity(0.08))
      .overlay {
        Capsule()
          .strokeBorder(
            Color.white.opacity(colorScheme == .dark ? 0.20 : 0.45),
            lineWidth: 0.5
          )
      }
    if reduceMotion {
      thumbFill
    } else {
      thumbFill.matchedGeometryEffect(id: "activeTabIndicator", in: selectionNamespace)
    }
  }
}

private struct MacCompactTabButtonStyle: ButtonStyle {
  let isSelected: Bool
  let accentColor: Color
  let reduceMotion: Bool

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .background {
        if configuration.isPressed {
          Capsule()
            .fill(isSelected ? accentColor.opacity(0.10) : Color.primary.opacity(0.08))
        }
      }
      .scaleEffect(!reduceMotion && configuration.isPressed ? 0.98 : 1.0)
      .animation(
        TimbreMotion.microInteraction(reduceMotion: reduceMotion), value: configuration.isPressed)
  }
}

private struct RootSidePaneCapsuleHost: View {
  let isTransitioning: Bool
  let onClose: () -> Void

  @AppStorage("playerSidePane") private var sidePane: FullPlayerView.SidePane = .lyrics
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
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
    .fixedSize()
  }
}

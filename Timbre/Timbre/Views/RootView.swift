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
    DispatchQueue.main.async {
      onWindow(nsView.window)
    }
  }
}

private enum WindowToolbarVisibilityController {
  private struct SavedItemState {
    let isHidden: Bool
    let alphaValue: CGFloat
    let isEnabled: Bool?
  }

  private struct SavedHostState {
    let view: NSView
    let isHidden: Bool
    let alphaValue: CGFloat
  }

  private struct SavedWindowState {
    let titleVisibility: NSWindow.TitleVisibility
    let toolbarWasVisible: Bool?
    let items: [String: SavedItemState]
    let hosts: [ObjectIdentifier: SavedHostState]
  }

  private static var savedByWindow: [ObjectIdentifier: SavedWindowState] = [:]
  private static weak var activeHostWindow: NSWindow?
  private static var restoreGenerationByWindow: [ObjectIdentifier: UInt64] = [:]

  static func registerHostWindow(_ window: NSWindow?) {
    if let window {
      activeHostWindow = window
    }
  }

  static func resolveWindow(_ fallback: NSWindow?) -> NSWindow? {
    activeHostWindow ?? fallback ?? NSApp.keyWindow ?? NSApp.mainWindow
  }

  static func isFullScreen(_ window: NSWindow?) -> Bool {
    guard let window = resolveWindow(window) else { return false }
    return window.styleMask.contains(.fullScreen)
  }

  private static func withoutAnimation(_ block: () -> Void) {
    NSAnimationContext.runAnimationGroup { context in
      context.duration = 0
      context.allowsImplicitAnimation = false
      block()
    }
  }

  private static func isTrafficLightView(_ view: NSView) -> Bool {
    let cls = NSStringFromClass(type(of: view))
    if cls.contains("TrafficLight") || cls.contains("CloseButton") || cls.contains("MinimizeButton") || cls.contains("ZoomButton") {
      return true
    }
    return view.frame.minX < 110 && view.frame.width <= 90 && view.frame.height <= 40
  }

  private static func recordAndHide(_ view: NSView, into hostMap: inout [ObjectIdentifier: SavedHostState]) {
    let hKey = ObjectIdentifier(view)
    if hostMap[hKey] == nil {
      hostMap[hKey] = SavedHostState(
        view: view,
        isHidden: view.isHidden,
        alphaValue: view.alphaValue
      )
    }
    if !view.isHidden { view.isHidden = true }
    if view.alphaValue != 0 { view.alphaValue = 0 }
  }

  private static func collectToolbarItemHosts(
    for itemView: NSView,
    into hostMap: inout [ObjectIdentifier: SavedHostState]
  ) {
    var current: NSView? = itemView.superview
    var depth = 0
    while let host = current, depth < 5 {
      let cls = NSStringFromClass(type(of: host))
      if cls.contains("ItemViewer") || cls.contains("ToolbarItem") || cls.contains("Glass") {
        recordAndHide(host, into: &hostMap)
      }
      if cls.contains("NSToolbarView") || cls.contains("TitlebarContainerView") {
        break
      }
      current = host.superview
      depth += 1
    }
  }

  private static func collectGlassChromeHosts(
    in root: NSView,
    into hostMap: inout [ObjectIdentifier: SavedHostState],
    depth: Int = 0
  ) {
    guard depth < 6 else { return }
    for subview in root.subviews {
      if isTrafficLightView(subview) { continue }
      let cls = NSStringFromClass(type(of: subview))
      let looksLikeButtonShell =
        (cls.contains("Glass") || cls.contains("ItemViewer") || cls.contains("ButtonGroup") || cls.contains("VisualEffect"))
        && subview.frame.height <= 56
        && subview.frame.width > 16

      if looksLikeButtonShell {
        recordAndHide(subview, into: &hostMap)
      }
      collectGlassChromeHosts(in: subview, into: &hostMap, depth: depth + 1)
    }
  }

  private static func collectTitleChromeHosts(
    in root: NSView,
    rootHeight: CGFloat,
    into hostMap: inout [ObjectIdentifier: SavedHostState],
    depth: Int = 0
  ) {
    guard depth < 6 else { return }
    for subview in root.subviews {
      if isTrafficLightView(subview) { continue }
      let cls = NSStringFromClass(type(of: subview))
      let inTopTitleBand = subview.frame.maxY >= rootHeight - 72 && subview.frame.height <= 44
      let isTitleLike =
        cls.contains("Title")
        || cls.contains("Label")
        || (subview is NSTextField && inTopTitleBand)

      if isTitleLike && inTopTitleBand {
        recordAndHide(subview, into: &hostMap)
      }
      collectTitleChromeHosts(in: subview, rootHeight: rootHeight, into: &hostMap, depth: depth + 1)
    }
  }

  static func setToolbarHidden(_ hidden: Bool, in window: NSWindow?) {
    guard let window = resolveWindow(window) else { return }
    let winKey = ObjectIdentifier(window)
    let fullScreen = window.styleMask.contains(.fullScreen)

    if hidden {
      restoreGenerationByWindow[winKey] = (restoreGenerationByWindow[winKey] ?? 0) &+ 1
      withoutAnimation {
        let existing = savedByWindow[winKey]
        let titleVis = existing?.titleVisibility ?? window.titleVisibility
        var itemMap = existing?.items ?? [:]
        var hostMap = existing?.hosts ?? [:]

        if window.titleVisibility != .hidden {
          window.titleVisibility = .hidden
        }

        if fullScreen {
          let wasVisible = existing?.toolbarWasVisible ?? window.toolbar?.isVisible
          if let toolbar = window.toolbar, toolbar.isVisible {
            toolbar.isVisible = false
          }
          savedByWindow[winKey] = SavedWindowState(
            titleVisibility: titleVis,
            toolbarWasVisible: wasVisible,
            items: itemMap,
            hosts: hostMap
          )
          return
        }

        if let toolbar = window.toolbar {
          for (idx, item) in toolbar.items.enumerated() {
            let key = "\(item.itemIdentifier.rawValue)#\(idx)"
            if let view = item.view {
              if itemMap[key] == nil {
                itemMap[key] = SavedItemState(
                  isHidden: view.isHidden,
                  alphaValue: view.alphaValue,
                  isEnabled: (view as? NSControl)?.isEnabled
                )
              }
              if !view.isHidden { view.isHidden = true }
              if view.alphaValue != 0 { view.alphaValue = 0 }
              if let control = view as? NSControl, control.isEnabled {
                control.isEnabled = false
              }
              collectToolbarItemHosts(for: view, into: &hostMap)
            }
          }
        }

        if let titlebarRoot = window.contentView?.superview {
          collectGlassChromeHosts(in: titlebarRoot, into: &hostMap)
          collectTitleChromeHosts(in: titlebarRoot, rootHeight: titlebarRoot.bounds.height, into: &hostMap)
        }

        savedByWindow[winKey] = SavedWindowState(
          titleVisibility: titleVis,
          toolbarWasVisible: existing?.toolbarWasVisible,
          items: itemMap,
          hosts: hostMap
        )
      }
    } else {
      restoreGenerationByWindow[winKey] = (restoreGenerationByWindow[winKey] ?? 0) &+ 1
      let gen = restoreGenerationByWindow[winKey] ?? 0
      let saved = savedByWindow.removeValue(forKey: winKey)

      withoutAnimation {
        if let saved, window.titleVisibility != saved.titleVisibility {
          window.titleVisibility = saved.titleVisibility
        }

        if let toolbar = window.toolbar {
          let targetVisible = saved?.toolbarWasVisible ?? true
          if toolbar.isVisible != targetVisible {
            toolbar.isVisible = targetVisible
          }
        }

        if let saved {
          for (_, entry) in saved.hosts {
            if entry.view.isHidden != entry.isHidden {
              entry.view.isHidden = entry.isHidden
            }
            if entry.view.alphaValue != entry.alphaValue {
              entry.view.alphaValue = entry.alphaValue
            }
          }
        }

        if let toolbar = window.toolbar {
          for (idx, item) in toolbar.items.enumerated() {
            let key = "\(item.itemIdentifier.rawValue)#\(idx)"
            if let view = item.view {
              if let state = saved?.items[key] {
                if view.isHidden != state.isHidden { view.isHidden = state.isHidden }
                if view.alphaValue != state.alphaValue { view.alphaValue = state.alphaValue }
                if let control = view as? NSControl, let wasEnabled = state.isEnabled {
                  if control.isEnabled != wasEnabled { control.isEnabled = wasEnabled }
                }
              } else {
                view.isHidden = false
                view.alphaValue = 1
                (view as? NSControl)?.isEnabled = true
              }
            }
          }
        }

        if let titlebarRoot = window.contentView?.superview {
          titlebarRoot.needsLayout = true
          titlebarRoot.layoutSubtreeIfNeeded()
        }
      }

      DispatchQueue.main.async {
        guard restoreGenerationByWindow[winKey] == gen,
              savedByWindow[winKey] == nil,
              let currentWindow = resolveWindow(window) else { return }
        withoutAnimation {
          if let toolbar = currentWindow.toolbar {
            let targetVisible = saved?.toolbarWasVisible ?? true
            if toolbar.isVisible != targetVisible {
              toolbar.isVisible = targetVisible
            }
            for item in toolbar.items {
              if let view = item.view {
                view.isHidden = false
                view.alphaValue = 1
                (view as? NSControl)?.isEnabled = true
              }
            }
          }
          if let titlebarRoot = currentWindow.contentView?.superview {
            titlebarRoot.needsLayout = true
            titlebarRoot.layoutSubtreeIfNeeded()
          }
        }
      }
    }
  }
}

private enum TitlebarSeparatorHider {
  static func hideSeparators(in window: NSWindow?) {
    guard let window else { return }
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
        subview.isHidden = true
        subview.alphaValue = 0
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

private struct ForceHideTitlebarSeparatorModifier: ViewModifier {
  let overlayVisible: Bool
  let transitionActive: Bool

  @State private var hostWindow: NSWindow?
  @State private var isFullScreen = false

  func body(content: Content) -> some View {
    content
      .background {
        WindowAccessor { window in
          if let window, window !== hostWindow {
            hostWindow = window
            WindowToolbarVisibilityController.registerHostWindow(window)
          }
          let target = WindowToolbarVisibilityController.resolveWindow(hostWindow)
          let fs = WindowToolbarVisibilityController.isFullScreen(target)
          if fs != isFullScreen {
            isFullScreen = fs
          }
          TitlebarSeparatorHider.hideSeparators(in: target)
        }
      }
      .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { note in
        let win = (note.object as? NSWindow) ?? WindowToolbarVisibilityController.resolveWindow(hostWindow)
        WindowToolbarVisibilityController.registerHostWindow(win)
        isFullScreen = true
        if overlayVisible {
          WindowToolbarVisibilityController.setToolbarHidden(true, in: win)
        }
      }
      .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { note in
        let win = (note.object as? NSWindow) ?? WindowToolbarVisibilityController.resolveWindow(hostWindow)
        WindowToolbarVisibilityController.registerHostWindow(win)
        isFullScreen = false
        WindowToolbarVisibilityController.setToolbarHidden(overlayVisible, in: win)
      }
      .onAppear {
        let target = WindowToolbarVisibilityController.resolveWindow(hostWindow)
        isFullScreen = WindowToolbarVisibilityController.isFullScreen(target)
        TitlebarSeparatorHider.hideSeparators(in: target)
        if overlayVisible {
          WindowToolbarVisibilityController.setToolbarHidden(true, in: target)
        }
      }
      .onChange(of: overlayVisible) { _, isVisible in
        let target = WindowToolbarVisibilityController.resolveWindow(hostWindow)
        isFullScreen = WindowToolbarVisibilityController.isFullScreen(target)
        TitlebarSeparatorHider.hideSeparators(in: target)
        WindowToolbarVisibilityController.setToolbarHidden(isVisible, in: target)
        if isVisible {
          DispatchQueue.main.async {
            let resolved = WindowToolbarVisibilityController.resolveWindow(hostWindow)
            WindowToolbarVisibilityController.setToolbarHidden(true, in: resolved)
          }
        }
      }
      .onChange(of: transitionActive) { _, isActive in
        let target = WindowToolbarVisibilityController.resolveWindow(hostWindow)
        TitlebarSeparatorHider.hideSeparators(in: target)
        if !isActive {
          WindowToolbarVisibilityController.setToolbarHidden(overlayVisible, in: target)
          TitlebarSeparatorHider.refreshSplitCursorRects(in: target)
        }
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

    if presented {
      let enterAnim: Animation =
        reduceMotion
        ? .easeOut(duration: 0.18)
        : .spring(response: 0.34, dampingFraction: 0.88, blendDuration: 0.08)
      withAnimation(enterAnim) {
        isPlayerOverlayVisible = true
        isFullPlayerAnimatingIn = true
      }
    } else {
      let exitAnim: Animation =
        reduceMotion
        ? .easeInOut(duration: 0.18)
        : .timingCurve(0.32, 0.0, 0.22, 1.0, duration: 0.32)
      withAnimation(exitAnim) {
        isPlayerOverlayVisible = false
        isFullPlayerAnimatingIn = false
      }
    }

    transitionResetTask = Task { @MainActor in
      let resetMs: UInt64 = presented ? 440 : 400
      try? await Task.sleep(for: .milliseconds(resetMs))
      guard !Task.isCancelled, generation == transitionGeneration else { return }
      var resetTx = Transaction()
      resetTx.animation = nil
      resetTx.disablesAnimations = true
      withTransaction(resetTx) {
        isPlayerTransitionActive = false
        isPlayerDismissing = false
      }
      let resolvedWindow = WindowToolbarVisibilityController.resolveWindow(nil)
      TitlebarSeparatorHider.refreshSplitCursorRects(in: resolvedWindow)
    }
  }

  private func presentInWindowPlayer() {
    setPlayerPresented(true)
  }

  private func dismissInWindowPlayer() {
    setPlayerPresented(false)
  }

  private func syncResolvedLayout(for size: CGSize) {
    if size.height.isFinite, size.height > 0 {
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
        let playerTransition: AnyTransition =
          reduceMotion
          ? .opacity
          : .move(edge: .bottom)

        fullPlayerView {
          dismissInWindowPlayer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.10, green: 0.08, blue: 0.14))
        .clipped()
        .ignoresSafeArea()
        .transition(playerTransition)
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
      fullPlayerView()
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
          navigation.showPlayer = true
        }
      }
    }
    .onChange(of: navigation.showPlayer) { _, newValue in
      if newValue {
        showCompactLyrics = false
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

  private func fullPlayerView(onClose: (() -> Void)? = nil) -> some View {
    let artworkKey = player.currentTrack?.artworkKey
    let initialArtwork: NSImage? = artworkKey.flatMap { key in
      library.artwork.image(forKey: key)
    }
    let initialPalette = PlayerPaletteCache.palette(forKey: artworkKey, artwork: initialArtwork)

    return FullPlayerView(
      initialArtwork: initialArtwork,
      initialPalette: initialPalette,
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

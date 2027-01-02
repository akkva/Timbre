import AppKit
import SwiftUI

private final class ToolbarContextMenuSuppressor: NSObject {
  private var localMonitor: Any?
  private weak var targetWindow: NSWindow?

  init(window: NSWindow) {
    self.targetWindow = window
    super.init()
    installMonitor()
  }

  deinit {
    if let localMonitor {
      NSEvent.removeMonitor(localMonitor)
    }
  }

  private func installMonitor() {
    localMonitor = NSEvent.addLocalMonitorForEvents(matching: .rightMouseDown) {
      [weak self] event in
      guard let self, let window = self.targetWindow, event.window === window else {
        return event
      }
      let locationInWindow = event.locationInWindow
      let titlebarHeight = window.frame.height - window.contentLayoutRect.height
      if locationInWindow.y >= window.frame.height - max(titlebarHeight, 56) {
        if let hitView = window.contentView?.hitTest(locationInWindow),
          hitView.menu(for: event) != nil
        {
          return event
        }
        return nil
      }
      return event
    }
  }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
  weak var mainWindow: NSWindow?
  weak var appModel: AppModel?
  var minimumWindowSize = NSSize(width: 920, height: 600)
  private var toolbarSuppressors: [ObjectIdentifier: ToolbarContextMenuSuppressor] = [:]
  private var dockMenuController: DockMenuController?

  func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
    guard let appModel else { return nil }
    if dockMenuController == nil {
      dockMenuController = DockMenuController(appModel: appModel)
    }
    return dockMenuController?.buildDockMenu()
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    NSWindow.allowsAutomaticWindowTabbing = false
  }

  func applicationWillTerminate(_ notification: Notification) {
    appModel?.sleepAssertion.releaseIfNeeded()
  }

  func attach(to window: NSWindow) {
    if window.identifier?.rawValue == "mini-player"
      || window.identifier?.rawValue == "equalizer"
      || window.identifier?.rawValue == "desktop-lyrics"
    {
      return
    }
    mainWindow = window
    if window.delegate !== self {
      window.delegate = self
    }
    window.tabbingMode = .disallowed
    window.isReleasedWhenClosed = false
    applyMinimumSize(to: window)

    let key = ObjectIdentifier(window)
    if toolbarSuppressors[key] == nil {
      toolbarSuppressors[key] = ToolbarContextMenuSuppressor(window: window)
    }
    if let toolbar = window.toolbar {
      toolbar.allowsUserCustomization = false
    }
    window.isExcludedFromWindowsMenu = true
    window.collectionBehavior.remove(.managed)
  }

  func applyMinimumSize(to window: NSWindow) {
    window.minSize = minimumWindowSize
    var frame = window.frame
    var resized = false
    if frame.width < minimumWindowSize.width {
      frame.size.width = minimumWindowSize.width
      resized = true
    }
    if frame.height < minimumWindowSize.height {
      frame.size.height = minimumWindowSize.height
      resized = true
    }
    if resized {
      window.setFrame(frame, display: true, animate: false)
    }
  }

  func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
    guard sender === mainWindow else { return frameSize }
    return NSSize(
      width: max(frameSize.width, minimumWindowSize.width),
      height: max(frameSize.height, minimumWindowSize.height)
    )
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    if sender === mainWindow {
      sender.orderOut(nil)
      return false
    }
    return true
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    let miniPlayers = NSApp.windows.filter { $0.identifier?.rawValue == "mini-player" }
    if let activeMini = miniPlayers.first(where: { $0.isVisible || $0.isMiniaturized })
      ?? miniPlayers.first
    {
      if activeMini.isMiniaturized {
        activeMini.deminiaturize(nil)
      }
      activeMini.makeKeyAndOrderFront(nil)
      sender.activate(ignoringOtherApps: true)
      return false
    }

    if let mainWindow, !mainWindow.isVisible {
      applyMinimumSize(to: mainWindow)
      mainWindow.makeKeyAndOrderFront(nil)
      sender.activate(ignoringOtherApps: true)
      return false
    }
    return true
  }
}

@MainActor
final class EqualizerWindowController: NSObject, NSWindowDelegate {
  private var window: NSWindow?
  private var hostingController: NSHostingController<AnyView>?

  func show(model: AppModel) {
    let rootView = AnyView(
      EqualizerWindowView()
        .environment(model.player)
        .environment(\.languageManager, model.language)
        .environment(\.locale, model.language.effectiveLocale)
        .applyTheme(model.theme)
    )

    if let window, let hostingController {
      hostingController.rootView = rootView
      window.title = L10n.tr("Equalizer")
      window.tabbingMode = .disallowed
      window.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
      return
    }

    let controller = NSHostingController(rootView: rootView)
    let newWindow = NSWindow(contentViewController: controller)
    newWindow.identifier = NSUserInterfaceItemIdentifier("equalizer")
    newWindow.title = L10n.tr("Equalizer")
    newWindow.setContentSize(NSSize(width: 500, height: 350))
    newWindow.minSize = NSSize(width: 460, height: 320)
    newWindow.styleMask = [.titled, .closable, .miniaturizable, .resizable]
    newWindow.tabbingMode = .disallowed
    newWindow.isReleasedWhenClosed = false
    newWindow.center()
    newWindow.delegate = self

    self.hostingController = controller
    self.window = newWindow

    newWindow.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }

  func windowWillClose(_ notification: Notification) {
  }
}

struct MainWindowAccessor: NSViewRepresentable {
  let onResolve: (NSWindow) -> Void

  func makeNSView(context: Context) -> NSView {
    let view = NSView()
    DispatchQueue.main.async {
      if let window = view.window {
        onResolve(window)
      }
    }
    return view
  }

  func updateNSView(_ nsView: NSView, context: Context) {
    DispatchQueue.main.async {
      if let window = nsView.window {
        onResolve(window)
      }
    }
  }
}

private struct MiniPlayerWindowConfigurator: NSViewRepresentable {
  let model: AppModel

  func makeNSView(context: Context) -> NSView {
    let view = NSView()
    DispatchQueue.main.async {
      configure(window: view.window)
    }
    return view
  }

  func updateNSView(_ nsView: NSView, context: Context) {
    DispatchQueue.main.async {
      configure(window: nsView.window)
    }
  }

  private func configure(window: NSWindow?) {
    guard let window else { return }
    window.identifier = NSUserInterfaceItemIdentifier("mini-player")
    window.setFrameAutosaveName("TimbreMiniPlayerWindow")
    let pinned = UserDefaults.standard.bool(forKey: "miniPlayerAlwaysOnTop")
    window.level = pinned ? .floating : .normal
    window.isOpaque = false
    window.backgroundColor = .clear
    window.hasShadow = true
    window.titlebarAppearsTransparent = true
    window.titleVisibility = .hidden
    window.isMovableByWindowBackground = false
    window.tabbingMode = .disallowed
    window.collectionBehavior.insert(.fullScreenAuxiliary)
    if let contentView = window.contentView {
      contentView.wantsLayer = true
      contentView.layer?.backgroundColor = NSColor.clear.cgColor
    }
    model.restoreMiniPlayerFrameIfNeeded(for: window)
    model.refreshMiniPlayerVisibility()
  }
}

@MainActor
@Observable
final class AppModel {
  let library: LibraryStore
  let queues: QueueStore
  let player: PlayerController
  let lyrics: LyricsStore
  let history: PlayHistoryStore
  let navigation = AppNavigation(defaults: .standard)
  let language = LanguageManager.shared
  let theme = ThemeManager.shared
  let updateManager: UpdateManager
  let equalizerWindow = EqualizerWindowController()
  let desktopLyricsWindow = DesktopLyricsWindowController()
  let sleepAssertion = SleepAssertionController()
  var didRunInitialLoad = false
  var isMiniPlayerVisible = false

  private static let miniPlayerPinnedKey = "miniPlayerAlwaysOnTop"
  private static let miniPlayerFrameKey = "miniPlayerWindowFrame"
  private var didRestoreMiniPlayerFrameInSession = false
  private var saveFrameTask: Task<Void, Never>?

  var isMiniPlayerPinned: Bool = UserDefaults.standard.bool(forKey: miniPlayerPinnedKey) {
    didSet {
      UserDefaults.standard.set(isMiniPlayerPinned, forKey: Self.miniPlayerPinnedKey)
      applyMiniPlayerWindowLevel()
    }
  }

  private var windowObservers: [NSObjectProtocol] = []

  func toggleMiniPlayerPinned() {
    isMiniPlayerPinned.toggle()
  }

  func applyMiniPlayerWindowLevel() {
    let targetLevel: NSWindow.Level = isMiniPlayerPinned ? .floating : .normal
    for window in NSApp.windows where window.identifier?.rawValue == "mini-player" {
      if window.level != targetLevel {
        window.level = targetLevel
      }
    }
  }

  func miniPlayerWindows() -> [NSWindow] {
    NSApp.windows.filter { $0.identifier?.rawValue == "mini-player" }
  }

  func miniPlayerWindow() -> NSWindow? {
    let windows = miniPlayerWindows()
    return windows.first(where: { $0.isVisible || $0.isKeyWindow }) ?? windows.first
  }

  func mainAppWindow() -> NSWindow? {
    NSApp.windows.first {
      let id = $0.identifier?.rawValue
      return id != "mini-player" && id != "equalizer" && id != "desktop-lyrics"
    }
  }

  func restoreMainWindowIfNeeded() {
    guard let mainWindow = mainAppWindow() else { return }
    if mainWindow.isMiniaturized {
      mainWindow.deminiaturize(nil)
    }
    mainWindow.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }

  func refreshMiniPlayerVisibility() {
    let visible = miniPlayerWindows().contains { $0.isVisible || $0.isMiniaturized }
    if isMiniPlayerVisible != visible {
      isMiniPlayerVisible = visible
    }
  }

  func saveMiniPlayerFrame(for window: NSWindow? = nil) {
    guard let window = window ?? miniPlayerWindow() else { return }
    let rect = window.frame
    guard rect.width >= 120, rect.height >= 80 else { return }
    let payload: [String: Double] = [
      "x": rect.origin.x,
      "y": rect.origin.y,
      "width": rect.size.width,
      "height": rect.size.height,
    ]
    UserDefaults.standard.set(payload, forKey: Self.miniPlayerFrameKey)
  }

  func scheduleSaveMiniPlayerFrame(for window: NSWindow?) {
    saveFrameTask?.cancel()
    saveFrameTask = Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(180))
      guard !Task.isCancelled else { return }
      self.saveMiniPlayerFrame(for: window)
    }
  }

  func restoreMiniPlayerFrameIfNeeded(for window: NSWindow) {
    guard !didRestoreMiniPlayerFrameInSession else { return }
    guard let dict = UserDefaults.standard.dictionary(forKey: Self.miniPlayerFrameKey),
      let x = dict["x"] as? Double,
      let y = dict["y"] as? Double,
      let width = dict["width"] as? Double,
      let height = dict["height"] as? Double,
      width >= 120, height >= 80
    else { return }

    var target = NSRect(x: x, y: y, width: width, height: height)
    let visibleScreens = NSScreen.screens.map(\.visibleFrame)
    if !visibleScreens.isEmpty {
      let intersectsAnyScreen = visibleScreens.contains { $0.intersects(target) }
      if !intersectsAnyScreen, let primary = NSScreen.main?.visibleFrame ?? visibleScreens.first {
        target.origin.x = min(max(target.origin.x, primary.minX), primary.maxX - target.width)
        target.origin.y = min(max(target.origin.y, primary.minY), primary.maxY - target.height)
      }
    }

    didRestoreMiniPlayerFrameInSession = true
    window.setFrame(target, display: true, animate: false)
  }

  private var isTogglingMiniPlayer = false

  func toggleMiniPlayer(openWindow: OpenWindowAction, hideMainWindowWhenOpening: Bool = true) {
    guard !isTogglingMiniPlayer else { return }
    isTogglingMiniPlayer = true
    defer {
      Task { @MainActor in
        try? await Task.sleep(for: .milliseconds(120))
        self.isTogglingMiniPlayer = false
      }
    }

    let existingMiniWindows = miniPlayerWindows()
    let hasOpenMiniPlayer =
      isMiniPlayerVisible || existingMiniWindows.contains { $0.isVisible || $0.isMiniaturized }

    if hasOpenMiniPlayer {
      if let primary = existingMiniWindows.first {
        saveMiniPlayerFrame(for: primary)
      }
      for win in existingMiniWindows {
        win.orderOut(nil)
        win.close()
      }
      isMiniPlayerVisible = false
      restoreMainWindowIfNeeded()
      return
    }

    openWindow(id: "mini-player")
    isMiniPlayerVisible = true
    if hideMainWindowWhenOpening {
      mainAppWindow()?.orderOut(nil)
    }

    Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(80))
      if let window = self.miniPlayerWindow() {
        self.restoreMiniPlayerFrameIfNeeded(for: window)
      }
      self.applyMiniPlayerWindowLevel()
      self.refreshMiniPlayerVisibility()
    }
  }

  func startObservingWindows() {
    guard windowObservers.isEmpty else { return }
    let center = NotificationCenter.default
    let names: [Notification.Name] = [
      NSWindow.didBecomeKeyNotification,
      NSWindow.didResignKeyNotification,
      NSWindow.willCloseNotification,
      NSWindow.didMiniaturizeNotification,
      NSWindow.didDeminiaturizeNotification,
      NSWindow.didMoveNotification,
      NSWindow.didResizeNotification,
    ]
    windowObservers = names.map { name in
      center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
        let win = notification.object as? NSWindow
        Task { @MainActor in
          guard let self else { return }
          if win?.identifier?.rawValue == "mini-player" {
            if name == NSWindow.willCloseNotification {
              self.saveMiniPlayerFrame(for: win)
              try? await Task.sleep(for: .milliseconds(50))
              let stillOpen = self.miniPlayerWindows().contains {
                $0 !== win && ($0.isVisible || $0.isMiniaturized)
              }
              self.isMiniPlayerVisible = stillOpen
              if !stillOpen {
                self.restoreMainWindowIfNeeded()
              }
              return
            } else if name == NSWindow.didMoveNotification || name == NSWindow.didResizeNotification
            {
              self.scheduleSaveMiniPlayerFrame(for: win)
            }
          }
          self.refreshMiniPlayerVisibility()
        }
      }
    }
  }

  init() {
    let support = Persistence.supportDirectory
    let documents = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0]
      .resolvingSymlinksInPath()
    let removable = true
    library = LibraryStore(
      directory: support,
      documentsURL: documents,
      reader: MetadataReader(),
      artwork: ArtworkCache(directory: support.appendingPathComponent("Artwork")),
      appFolderRemovable: removable
    )
    queues = QueueStore(directory: support)
    history = PlayHistoryStore(directory: support)
    player = PlayerController(
      library: library,
      queues: queues,
      history: history,
      engine: AudioEngine(),
      settingsURL: support.appendingPathComponent("settings.json")
    )
    library.onTracksRemapped = { [weak player, weak queues, weak history] map in
      if let player {
        player.tracksRemapped(map)
      } else {
        queues?.remapTracks(map)
        history?.remapTracks(map)
      }
    }
    lyrics = LyricsStore(directory: support.appendingPathComponent("Lyrics"))
    updateManager = UpdateManager()
  }
}

extension EnvironmentValues {
  @Entry var lyricsStore = LyricsStore(
    directory: Persistence.supportDirectory.appendingPathComponent("Lyrics"))
  @Entry var desktopLyricsController: DesktopLyricsWindowController? = nil
  @Entry var desktopLyricsToggleHandler: ((Bool) -> Void)? = nil
  @Entry var miniPlayerToggleHandler: (() -> Void)? = nil
}

// MARK: - Dock Menu Integration

@MainActor
final class DockMenuController: NSObject, NSMenuDelegate {
  private weak var appModel: AppModel?
  private var currentTrackID: String?

  init(appModel: AppModel) {
    self.appModel = appModel
    super.init()
  }

  func buildDockMenu() -> NSMenu {
    let menu = NSMenu()
    menu.autoenablesItems = false
    menu.delegate = self

    guard let model = appModel else { return menu }
    let player = model.player
    let library = model.library
    let queue = model.queues.active
    let track = player.currentTrack

    let nowPlayingHeader = NSMenuItem(
      title: L10n.tr("Now Playing"),
      action: nil,
      keyEquivalent: ""
    )
    nowPlayingHeader.isEnabled = false
    menu.addItem(nowPlayingHeader)

    if let track {
      let titleItem = NSMenuItem(title: "  \(track.title)", action: nil, keyEquivalent: "")
      titleItem.isEnabled = false
      menu.addItem(titleItem)

      let artistText = L10n.displayArtist(track.artist)
      let artistItem = NSMenuItem(
        title: "  \(artistText) — \(track.album)",
        action: nil,
        keyEquivalent: ""
      )
      artistItem.isEnabled = false
      menu.addItem(artistItem)

      currentTrackID = track.id

      let isFav = library.isFavourite(track.id)
      let favItem = NSMenuItem(
        title: isFav ? L10n.tr("Remove from Favourites") : L10n.tr("Favourite"),
        action: #selector(toggleFavourite(_:)),
        keyEquivalent: ""
      )
      favItem.target = self
      favItem.state = .off
      menu.addItem(favItem)
    } else {
      let emptyItem = NSMenuItem(
        title: "  \(L10n.tr("Not Playing"))", action: nil, keyEquivalent: "")
      emptyItem.isEnabled = false
      menu.addItem(emptyItem)
      currentTrackID = nil
    }

    menu.addItem(.separator())

    let repeatSubmenu = NSMenu(title: L10n.tr("Repeat"))
    repeatSubmenu.autoenablesItems = false
    let currentRepeat = queue?.repeatMode ?? .off

    let repeatOff = NSMenuItem(
      title: repeatOptionTitle(.off, language: model.language),
      action: #selector(setRepeatOff(_:)),
      keyEquivalent: ""
    )
    repeatOff.target = self
    repeatOff.state = currentRepeat == .off ? .on : .off
    repeatOff.isEnabled = queue != nil
    repeatSubmenu.addItem(repeatOff)

    let repeatOne = NSMenuItem(
      title: repeatOptionTitle(.one, language: model.language),
      action: #selector(setRepeatOne(_:)),
      keyEquivalent: ""
    )
    repeatOne.target = self
    repeatOne.state = currentRepeat == .one ? .on : .off
    repeatOne.isEnabled = queue != nil
    repeatSubmenu.addItem(repeatOne)

    let repeatAll = NSMenuItem(
      title: repeatOptionTitle(.all, language: model.language),
      action: #selector(setRepeatAll(_:)),
      keyEquivalent: ""
    )
    repeatAll.target = self
    repeatAll.state = currentRepeat == .all ? .on : .off
    repeatAll.isEnabled = queue != nil
    repeatSubmenu.addItem(repeatAll)

    let repeatParent = NSMenuItem(title: L10n.tr("Repeat"), action: nil, keyEquivalent: "")
    repeatParent.submenu = repeatSubmenu
    menu.addItem(repeatParent)

    let isShuffle = queue?.shuffle ?? false
    let shuffleItem = NSMenuItem(
      title: L10n.tr("Shuffle"),
      action: #selector(toggleShuffle(_:)),
      keyEquivalent: ""
    )
    shuffleItem.target = self
    shuffleItem.state = isShuffle ? .on : .off
    shuffleItem.isEnabled = queue != nil
    menu.addItem(shuffleItem)

    menu.addItem(.separator())

    let playPauseItem = NSMenuItem(
      title: player.isPlaying ? L10n.tr("Pause") : L10n.tr("Play"),
      action: #selector(togglePlayPause(_:)),
      keyEquivalent: ""
    )
    playPauseItem.target = self
    playPauseItem.isEnabled = track != nil
    menu.addItem(playPauseItem)

    let nextItem = NSMenuItem(
      title: L10n.tr("Next"),
      action: #selector(playNextTrack(_:)),
      keyEquivalent: ""
    )
    nextItem.target = self
    nextItem.isEnabled = track != nil
    menu.addItem(nextItem)

    let prevItem = NSMenuItem(
      title: L10n.tr("Previous"),
      action: #selector(playPreviousTrack(_:)),
      keyEquivalent: ""
    )
    prevItem.target = self
    prevItem.isEnabled = track != nil
    menu.addItem(prevItem)

    menu.addItem(.separator())

    if let track {
      let goToMenu = NSMenu(title: L10n.tr("Go to"))
      let goToArtist = NSMenuItem(
        title: L10n.tr("Artist"),
        action: #selector(goToArtist(_:)),
        keyEquivalent: ""
      )
      goToArtist.target = self
      goToMenu.addItem(goToArtist)

      let goToAlbum = NSMenuItem(
        title: L10n.tr("Album"),
        action: #selector(goToAlbum(_:)),
        keyEquivalent: ""
      )
      goToAlbum.target = self
      goToMenu.addItem(goToAlbum)

      let goToParent = NSMenuItem(title: L10n.tr("Go to"), action: nil, keyEquivalent: "")
      goToParent.submenu = goToMenu
      menu.addItem(goToParent)

      if model.library.url(for: track) != nil {
        let revealItem = NSMenuItem(
          title: L10n.tr("Show in Finder"),
          action: #selector(revealInFinder(_:)),
          keyEquivalent: ""
        )
        revealItem.target = self
        menu.addItem(revealItem)
      }
    }

    return menu
  }

  private func repeatOptionTitle(
    _ mode: RepeatMode,
    language: LanguageManager
  ) -> String {
    let l10nKey: String
    let englishTitle: String

    switch mode {
    case .off:
      l10nKey = "Repeat Off"
      englishTitle = "Off"
    case .one:
      l10nKey = "Repeat One"
      englishTitle = "One"
    case .all:
      l10nKey = "Repeat All"
      englishTitle = "All"
    }

    let localized = L10n.tr(l10nKey)
    let langCode = language.effectiveLocale.language.languageCode?.identifier ?? "en"
    if langCode.hasPrefix("en") || localized == l10nKey {
      return englishTitle
    }
    return localized
  }

  @objc private func toggleFavourite(_ sender: Any?) {
    guard let model = appModel, let id = currentTrackID else { return }
    model.library.toggleFavourite(id)
  }

  @objc private func setRepeatOff(_ sender: Any?) {
    applyRepeatMode(.off)
  }

  @objc private func setRepeatAll(_ sender: Any?) {
    applyRepeatMode(.all)
  }

  @objc private func setRepeatOne(_ sender: Any?) {
    applyRepeatMode(.one)
  }

  private func applyRepeatMode(_ target: RepeatMode) {
    guard let model = appModel else { return }
    var guardCount = 0
    while model.queues.active?.repeatMode != target && guardCount < 4 {
      model.player.cycleRepeat()
      guardCount += 1
    }
  }

  @objc private func toggleShuffle(_ sender: Any?) {
    appModel?.player.toggleShuffle()
  }

  @objc private func togglePlayPause(_ sender: Any?) {
    appModel?.player.togglePlayPause()
  }

  @objc private func playNextTrack(_ sender: Any?) {
    appModel?.player.next()
  }

  @objc private func playPreviousTrack(_ sender: Any?) {
    appModel?.player.previous()
  }

  @objc private func goToArtist(_ sender: Any?) {
    guard let model = appModel, let track = model.player.currentTrack else { return }
    model.restoreMainWindowIfNeeded()
    model.navigation.navigateToArtist(track.artist)
  }

  @objc private func goToAlbum(_ sender: Any?) {
    guard let model = appModel, let track = model.player.currentTrack else { return }
    model.restoreMainWindowIfNeeded()
    if let album = model.library.albums.first(where: {
      $0.title == track.album && ($0.artist == track.albumArtist || $0.artist == track.artist)
    }) ?? model.library.albums.first(where: { $0.title == track.album }) {
      model.navigation.navigateToAlbum(album)
    }
  }

  @objc private func revealInFinder(_ sender: Any?) {
    guard let model = appModel,
      let track = model.player.currentTrack,
      let url = model.library.url(for: track)
    else { return }
    NSWorkspace.shared.activateFileViewerSelecting([url])
  }
}

@main
struct TimbreMacApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
  @State private var model = AppModel()
  @State private var newPlaylist = NewPlaylistPrompt()
  @State private var songInfo = SongInfoPrompt()
  @State private var deletePrompt = DeleteItemPrompt()
  @State private var spacebarMonitor: Any?
  @AppStorage("miniPlayerAlwaysOnTop") private var miniPlayerAlwaysOnTop = false
  @AppStorage("preventSystemSleepDuringPlayback") private var preventSystemSleepDuringPlayback =
    false
  @State private var menuUpdateTrigger = UUID()
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.openWindow) private var openWindow

  var body: some Scene {
    WindowGroup(id: "main") {
      RootView()
        .background {
          MainWindowAccessor { window in
            appDelegate.attach(to: window)
          }
        }
        .environment(model)
        .environment(model.library)
        .environment(model.queues)
        .environment(model.player)
        .environment(model.history)
        .environment(newPlaylist)
        .environment(songInfo)
        .environment(deletePrompt)
        .environment(\.lyricsStore, model.lyrics)
        .environment(\.desktopLyricsController, model.desktopLyricsWindow)
        .environment(
          \.desktopLyricsToggleHandler,
          { [model] visible in
            if visible {
              model.desktopLyricsWindow.show(model: model)
            } else {
              model.desktopLyricsWindow.hide()
            }
          }
        )
        .environment(\.miniPlayerToggleHandler) {
          model.toggleMiniPlayer(openWindow: openWindow)
        }
        .environment(\.appNavigation, model.navigation)
        .environment(\.languageManager, model.language)
        .environment(\.locale, model.language.effectiveLocale)
        .environment(\.toastManager, ToastManager.shared)
        .environment(\.updateManager, model.updateManager)
        .applyTheme(model.theme)
        .task {
          appDelegate.appModel = model
          PlaybackNotificationManager.shared.configure(appModel: model)
          model.player.onTrackChangedNotification = {
            [weak library = model.library] track, isPlaying in
            guard let library else { return }
            PlaybackNotificationManager.shared.notifyTrackChanged(
              track: track,
              artwork: library.artwork,
              isPlaying: isPlaying
            )
          }
          installSpacebarMonitorIfNeeded()
          model.startObservingWindows()
          model.refreshMiniPlayerVisibility()
          guard !model.didRunInitialLoad else { return }
          model.didRunInitialLoad = true
          model.isMiniPlayerPinned = miniPlayerAlwaysOnTop
          model.applyMiniPlayerWindowLevel()
          model.sleepAssertion.sync(
            shouldPreventSleep: preventSystemSleepDuringPlayback && model.player.isPlaying
          )
          if model.desktopLyricsWindow.settings.isVisible {
            model.desktopLyricsWindow.restoreIfNeeded(model: model)
          }
          await model.updateManager.checkForUpdates(manual: false)
        }
        .task {
          guard !model.didRunInitialLoad || model.player.currentTrack == nil else { return }
          if model.player.currentTrack == nil && !model.player.isPlaying {
            model.player.restore()
          }
          await model.library.rescan()
          if model.player.currentTrack == nil && !model.player.isPlaying {
            model.player.restore()
          }
        }
    }
    .defaultSize(width: 920, height: 600)
    .windowResizability(.contentMinSize)
    .onChange(of: scenePhase) { _, newPhase in
      if newPhase != .active {
        model.saveMiniPlayerFrame()
        model.player.persistPosition()
      } else {
        model.player.reconcileOnForeground()
        model.desktopLyricsWindow.refreshHoverStateIfNeeded()
      }
      model.refreshMiniPlayerVisibility()
    }
    .onChange(of: miniPlayerAlwaysOnTop) { _, newValue in
      if model.isMiniPlayerPinned != newValue {
        model.isMiniPlayerPinned = newValue
      }
      menuUpdateTrigger = UUID()
    }
    .onChange(of: preventSystemSleepDuringPlayback) { _, isEnabled in
      model.sleepAssertion.sync(
        shouldPreventSleep: isEnabled && model.player.isPlaying
      )
    }
    .onChange(of: model.player.isPlaying) { _, isPlaying in
      model.sleepAssertion.sync(
        shouldPreventSleep: preventSystemSleepDuringPlayback && isPlaying
      )
    }
    .commands {
      CommandGroup(replacing: .newItem) {
        EmptyView()
      }

      CommandGroup(replacing: .appSettings) {
        EmptyView()
      }

      CommandMenu(L10n.tr("View")) {
        Button(L10n.tr("Songs")) { model.navigation.selectSidebar(.songs) }
          .keyboardShortcut("1", modifiers: .command)
        Button(L10n.tr("Albums")) { model.navigation.selectSidebar(.albums) }
          .keyboardShortcut("2", modifiers: .command)
        Button(L10n.tr("Artists")) { model.navigation.selectSidebar(.artists) }
          .keyboardShortcut("3", modifiers: .command)

        Divider()

        Button(L10n.tr("Toggle Lyrics Panel")) {
          model.navigation.toggleSidePanel(.lyrics)
        }
        .keyboardShortcut("l", modifiers: [.command, .shift])

        Button(L10n.tr("Toggle Queue Panel")) {
          model.navigation.toggleSidePanel(.queue)
        }
        .keyboardShortcut("q", modifiers: [.command, .shift])

        Divider()

        Menu(L10n.tr("Library")) {
          Button(L10n.tr("Find Songs")) {
            model.navigation.requestSearchFocus()
          }
          .keyboardShortcut("f", modifiers: .command)

          Button(L10n.tr("Rescan Library")) {
            Task { await model.library.rescan() }
          }
          .keyboardShortcut("r", modifiers: .command)
          .disabled(model.library.isScanning)
        }
      }

      viewMenuCommands()
      windowMenuCommands()
      playbackMenuCommands()
    }

    WindowGroup(L10n.tr("Mini Player"), id: "mini-player") {
      CompactMiniWindowView()
        .background {
          MiniPlayerWindowConfigurator(model: model)
        }
        .environment(model)
        .environment(model.library)
        .environment(model.queues)
        .environment(model.player)
        .environment(model.history)
        .environment(newPlaylist)
        .environment(songInfo)
        .environment(deletePrompt)
        .environment(\.lyricsStore, model.lyrics)
        .environment(\.desktopLyricsController, model.desktopLyricsWindow)
        .environment(
          \.desktopLyricsToggleHandler,
          { [model] visible in
            if visible {
              model.desktopLyricsWindow.show(model: model)
            } else {
              model.desktopLyricsWindow.hide()
            }
          }
        )
        .environment(\.miniPlayerToggleHandler) {
          model.toggleMiniPlayer(openWindow: openWindow)
        }
        .environment(\.appNavigation, model.navigation)
        .environment(\.languageManager, model.language)
        .environment(\.locale, model.language.effectiveLocale)
        .environment(\.toastManager, ToastManager.shared)
        .applyTheme(model.theme)
    }
    .windowStyle(.plain)
    .defaultSize(width: 310, height: 148)
    .windowResizability(.contentSize)
  }

  @CommandsBuilder
  private func viewMenuCommands() -> some Commands {
    CommandGroup(after: .sidebar) {
      Button {
        model.desktopLyricsWindow.setLocked(!model.desktopLyricsWindow.settings.isLocked)
      } label: {
        Text(
          model.desktopLyricsWindow.settings.isLocked
            ? L10n.tr("Unlock Desktop Lyrics")
            : L10n.tr("Lock Desktop Lyrics")
        )
      }
      .keyboardShortcut("l", modifiers: [.command, .option, .shift])

      Toggle(
        isOn: Binding(
          get: { miniPlayerAlwaysOnTop },
          set: { newValue in
            miniPlayerAlwaysOnTop = newValue
            model.isMiniPlayerPinned = newValue
            menuUpdateTrigger = UUID()
          }
        )
      ) {
        Text(L10n.tr("Pin Mini Player on Top"))
      }
      .id(menuUpdateTrigger)
    }
  }

  @CommandsBuilder
  private func windowMenuCommands() -> some Commands {
    CommandGroup(before: .windowList) {
      Button {
        model.toggleMiniPlayer(openWindow: openWindow)
      } label: {
        menuItemLabel(L10n.tr("Mini Player"), systemImage: "pip.enter")
      }
      .keyboardShortcut("n", modifiers: [.command, .shift])

      Button {
        model.equalizerWindow.show(model: model)
      } label: {
        menuItemLabel(L10n.tr("Equalizer"), systemImage: "slider.vertical.3")
      }
      .keyboardShortcut("e", modifiers: [.command, .shift])

      Button {
        model.desktopLyricsWindow.toggle(model: model)
      } label: {
        menuItemLabel(L10n.tr("Desktop Lyrics"), systemImage: "quote.bubble")
      }
      .keyboardShortcut("d", modifiers: [.command, .shift])

      Divider()
    }
  }

  @CommandsBuilder
  private func playbackMenuCommands() -> some Commands {
    CommandMenu(L10n.tr("Playback")) {
      Button(L10n.tr("Play or Pause")) {
        model.player.togglePlayPause()
      }
      .keyboardShortcut("p", modifiers: .command)
      .disabled(model.player.currentTrack == nil)

      Button(L10n.tr("Previous")) {
        model.player.previous()
      }
      .keyboardShortcut(.leftArrow, modifiers: .command)
      .disabled(model.player.currentTrack == nil)

      Button(L10n.tr("Next")) {
        model.player.next()
      }
      .keyboardShortcut(.rightArrow, modifiers: .command)
      .disabled(model.player.currentTrack == nil)

      Button(L10n.tr("Seek Backward 10s")) {
        model.player.seek(by: -10)
      }
      .keyboardShortcut(.leftArrow, modifiers: [.command, .shift])
      .disabled(model.player.currentTrack == nil)

      Button(L10n.tr("Seek Forward 10s")) {
        model.player.seek(by: 10)
      }
      .keyboardShortcut(.rightArrow, modifiers: [.command, .shift])
      .disabled(model.player.currentTrack == nil)

      Divider()

      Button(L10n.tr("Volume Up")) {
        let next = min(1.0, model.player.volume + 0.05)
        model.player.volume = next
        if model.player.isMuted { model.player.isMuted = false }
        let pct = Int((model.player.volume * 100).rounded())
        ToastManager.shared.show(
          L10n.tr("Volume: %@", "\(pct)%"),
          systemImage: "speaker.wave.2.fill",
          duration: 1.5
        )
      }
      .keyboardShortcut(.upArrow, modifiers: .command)

      Button(L10n.tr("Volume Down")) {
        let next = max(0.0, model.player.volume - 0.05)
        model.player.volume = next
        let pct = Int(((model.player.isMuted ? 0 : model.player.volume) * 100).rounded())
        ToastManager.shared.show(
          L10n.tr("Volume: %@", "\(pct)%"),
          systemImage: next <= 0.001 ? "speaker.slash.fill" : "speaker.wave.1.fill",
          duration: 1.5
        )
      }
      .keyboardShortcut(.downArrow, modifiers: .command)

      Button(model.player.isMuted ? L10n.tr("Unmute") : L10n.tr("Mute")) {
        model.player.toggleMute()
        ToastManager.shared.show(
          model.player.isMuted ? L10n.tr("Muted") : L10n.tr("Unmuted"),
          systemImage: model.player.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
          duration: 1.5
        )
      }
      .keyboardShortcut("m", modifiers: [.command, .shift])

      Divider()

      Button(L10n.tr("Shuffle")) {
        model.player.toggleShuffle()
      }
      .keyboardShortcut("s", modifiers: [.command, .shift])

      Button(L10n.tr("Repeat")) {
        model.player.cycleRepeat()
      }
      .keyboardShortcut("r", modifiers: [.command, .shift])

      Divider()

      Button(L10n.tr("Open Now Playing")) {
        model.navigation.showPlayer.toggle()
      }
      .keyboardShortcut("p", modifiers: [.command, .shift])
    }
  }

  private func menuItemLabel(_ title: String, systemImage: String) -> some View {
    Label(title, systemImage: systemImage)
  }

  @MainActor
  private func installSpacebarMonitorIfNeeded() {
    guard spacebarMonitor == nil else { return }
    spacebarMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [model] event in
      let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
      let disallowedModifiers: NSEvent.ModifierFlags = [.command, .control, .option]
      guard event.keyCode == 49, modifiers.isDisjoint(with: disallowedModifiers) else {
        return event
      }

      if let responder = NSApp.keyWindow?.firstResponder {
        if responder is NSTextView || responder is NSTextField {
          return event
        }
      }

      guard model.player.currentTrack != nil else {
        return event
      }

      Task { @MainActor in
        model.player.togglePlayPause()
      }
      return nil
    }
  }
}

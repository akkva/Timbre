import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    weak var mainWindow: NSWindow?
    var minimumWindowSize = NSSize(width: 920, height: 600)

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    func attach(to window: NSWindow) {
        if window.identifier?.rawValue == "mini-player"
            || window.identifier?.rawValue == "equalizer"
            || window.identifier?.rawValue == "desktop-lyrics" {
            return
        }
        mainWindow = window
        if window.delegate !== self {
            window.delegate = self
        }
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        applyMinimumSize(to: window)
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

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let mainWindow, !mainWindow.isVisible {
            applyMinimumSize(to: mainWindow)
            mainWindow.makeKeyAndOrderFront(nil)
            sender.activate(ignoringOtherApps: true)
            return false
        }
        return true
    }
}

/// Manages a single reusable NSWindow for the Equalizer so macOS does not
/// auto-populate an extra untitled/unshortcutted item in the Window menu.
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
        // Keep window instance alive so reopening is instant and state stays intact.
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

/// Configures the mini-player window so the underlying NSWindow is transparent
/// without hijacking drag gestures inside the queue/drawer area.
private struct MiniPlayerWindowConfigurator: NSViewRepresentable {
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
        window.isOpaque = false
        window.backgroundColor = .clear
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = false
        window.tabbingMode = .disallowed
    }
}

/// Owns the long-lived stores for the running macOS app.
@MainActor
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
    var didRunInitialLoad = false

    init() {
        let support = Persistence.supportDirectory
        // The Mac has no per-app folder in Files; the built-in root is the user's Music folder.
        let documents = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0].resolvingSymlinksInPath()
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
    @Entry var lyricsStore = LyricsStore(directory: Persistence.supportDirectory.appendingPathComponent("Lyrics"))
    @Entry var desktopLyricsController: DesktopLyricsWindowController? = nil
    @Entry var desktopLyricsToggleHandler: ((Bool) -> Void)? = nil
}

@main
struct TimbreMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()
    @State private var newPlaylist = NewPlaylistPrompt()
    @State private var songInfo = SongInfoPrompt()
    @State private var deletePrompt = DeleteItemPrompt()
    @State private var spacebarMonitor: Any?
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
                .environment(model.library)
                .environment(model.queues)
                .environment(model.player)
                .environment(model.history)
                .environment(newPlaylist)
                .environment(songInfo)
                .environment(deletePrompt)
                .environment(\.lyricsStore, model.lyrics)
                .environment(\.desktopLyricsController, model.desktopLyricsWindow)
                .environment(\.desktopLyricsToggleHandler, { [model] visible in
                    if visible {
                        model.desktopLyricsWindow.show(model: model)
                    } else {
                        model.desktopLyricsWindow.hide()
                    }
                })
                .environment(\.appNavigation, model.navigation)
                .environment(\.languageManager, model.language)
                .environment(\.locale, model.language.effectiveLocale)
                .environment(\.toastManager, ToastManager.shared)
                .environment(\.updateManager, model.updateManager)
                .applyTheme(model.theme)
                .task {
                    installSpacebarMonitorIfNeeded()
                    guard !model.didRunInitialLoad else { return }
                    model.didRunInitialLoad = true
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
                    // Tracks whose folder was unreachable at launch may be playable now.
                    if model.player.currentTrack == nil && !model.player.isPlaying {
                        model.player.restore()
                    }
                }
        }
        .defaultSize(width: 920, height: 600)
        .windowResizability(.contentMinSize)
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase != .active {
                model.player.persistPosition()
            } else {
                model.player.reconcileOnForeground()
                model.desktopLyricsWindow.refreshHoverStateIfNeeded()
            }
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

            CommandGroup(after: .windowArrangement) {
                Button(L10n.tr("Mini Player")) {
                    openWindow(id: "mini-player")
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])

                Button(L10n.tr("Equalizer")) {
                    model.equalizerWindow.show(model: model)
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])

                Button(L10n.tr("Desktop Lyrics")) {
                    model.desktopLyricsWindow.toggle(model: model)
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])

                Button(
                    model.desktopLyricsWindow.settings.isLocked
                        ? L10n.tr("Unlock Desktop Lyrics")
                        : L10n.tr("Lock Desktop Lyrics")
                ) {
                    model.desktopLyricsWindow.setLocked(!model.desktopLyricsWindow.settings.isLocked)
                }
                .keyboardShortcut("l", modifiers: [.command, .option, .shift])
            }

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

        WindowGroup(L10n.tr("Mini Player"), id: "mini-player") {
            CompactMiniWindowView()
                .background {
                    MiniPlayerWindowConfigurator()
                }
                .environment(model.library)
                .environment(model.queues)
                .environment(model.player)
                .environment(model.history)
                .environment(newPlaylist)
                .environment(songInfo)
                .environment(deletePrompt)
                .environment(\.lyricsStore, model.lyrics)
                .environment(\.desktopLyricsController, model.desktopLyricsWindow)
                .environment(\.desktopLyricsToggleHandler, { [model] visible in
                    if visible {
                        model.desktopLyricsWindow.show(model: model)
                    } else {
                        model.desktopLyricsWindow.hide()
                    }
                })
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
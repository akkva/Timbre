import AppKit
import Observation
import SwiftUI

enum DesktopLyricsAlignment: String, CaseIterable, Identifiable {
    case leading
    case center
    case trailing

    var id: String { rawValue }

    var title: String {
        switch self {
        case .leading: L10n.tr("Left")
        case .center: L10n.tr("Center")
        case .trailing: L10n.tr("Right")
        }
    }

    var horizontalAlignment: HorizontalAlignment {
        switch self {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }

    var frameAlignment: Alignment {
        switch self {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }

    var textAlignment: TextAlignment {
        switch self {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }
}

enum DesktopLyricsAnimation: String, CaseIterable, Identifiable {
    case none
    case fade
    case slideUp
    case pop
    case softFocus
    case dualFlip
    case dualFade
    case dualSlideUp

    var id: String { rawValue }

    private var englishTitle: String {
        switch self {
        case .none: "None"
        case .fade: "Fade"
        case .slideUp: "Slide Up"
        case .pop: "Pop"
        case .softFocus: "Soft Focus"
        case .dualFlip: "Dual Flip"
        case .dualFade: "Dual Fade"
        case .dualSlideUp: "Dual Slide Up"
        }
    }

    private var l10nKey: String {
        switch self {
        case .none: "None"
        case .fade: "LyricFade"
        case .slideUp: "LyricSlideUp"
        case .pop: "LyricPop"
        case .softFocus: "LyricSoftFocus"
        case .dualFlip: "LyricDualFlip"
        case .dualFade: "LyricDualFade"
        case .dualSlideUp: "LyricDualSlideUp"
        }
    }

    var title: String {
        let translated = L10n.tr(l10nKey)
        return translated == l10nKey ? englishTitle : translated
    }
}

@MainActor
@Observable
final class DesktopLyricsSettings {
    private enum Keys {
        static let visible = "timbre.desktopLyrics.visible"
        static let locked = "timbre.desktopLyrics.locked"
        static let fontSize = "timbre.desktopLyrics.fontSize"
        static let showTranslation = "timbre.desktopLyrics.showTranslation"
        static let panelWidth = "timbre.desktopLyrics.panelWidth"
        static let alignment = "timbre.desktopLyrics.alignment"
        static let animation = "timbre.desktopLyrics.animation"
        static let originX = "timbre.desktopLyrics.originX"
        static let originY = "timbre.desktopLyrics.originY"
        static let hasSavedOrigin = "timbre.desktopLyrics.hasSavedOrigin"
    }

    static let minWidth: CGFloat = 420
    static let maxWidth: CGFloat = 1800
    static let defaultWidth: CGFloat = 700
    static let defaultHeight: CGFloat = 148

    var isVisible: Bool {
        didSet { UserDefaults.standard.set(isVisible, forKey: Keys.visible) }
    }
    var isLocked: Bool {
        didSet { UserDefaults.standard.set(isLocked, forKey: Keys.locked) }
    }
    var fontSize: CGFloat {
        didSet { UserDefaults.standard.set(Double(fontSize), forKey: Keys.fontSize) }
    }
    var showTranslation: Bool {
        didSet { UserDefaults.standard.set(showTranslation, forKey: Keys.showTranslation) }
    }
    var panelWidth: CGFloat {
        didSet {
            let clamped = Self.clampWidth(panelWidth)
            if panelWidth != clamped {
                panelWidth = clamped
                return
            }
            UserDefaults.standard.set(Double(clamped), forKey: Keys.panelWidth)
        }
    }
    var alignment: DesktopLyricsAlignment {
        didSet { UserDefaults.standard.set(alignment.rawValue, forKey: Keys.alignment) }
    }
    var animation: DesktopLyricsAnimation {
        didSet { UserDefaults.standard.set(animation.rawValue, forKey: Keys.animation) }
    }
    var isNearTop: Bool = false

    private(set) var savedOrigin: NSPoint?

    init() {
        let defaults = UserDefaults.standard
        self.isVisible = defaults.object(forKey: Keys.visible) as? Bool ?? false
        self.isLocked = defaults.object(forKey: Keys.locked) as? Bool ?? false

        let savedSize = defaults.object(forKey: Keys.fontSize) as? Double ?? 26
        self.fontSize = CGFloat(min(max(savedSize, 16), 54))

        self.showTranslation = defaults.object(forKey: Keys.showTranslation) as? Bool ?? true

        let savedWidth = defaults.object(forKey: Keys.panelWidth) as? Double ?? Double(Self.defaultWidth)
        self.panelWidth = Self.clampWidth(CGFloat(savedWidth))

        if let rawAlign = defaults.string(forKey: Keys.alignment),
           let parsed = DesktopLyricsAlignment(rawValue: rawAlign) {
            self.alignment = parsed
        } else {
            self.alignment = .center
        }

        if let rawAnim = defaults.string(forKey: Keys.animation),
           let parsedAnim = DesktopLyricsAnimation(rawValue: rawAnim) {
            self.animation = parsedAnim
        } else {
            self.animation = .slideUp
        }

        if defaults.bool(forKey: Keys.hasSavedOrigin) {
            let x = defaults.double(forKey: Keys.originX)
            let y = defaults.double(forKey: Keys.originY)
            if x.isFinite, y.isFinite {
                self.savedOrigin = NSPoint(x: x, y: y)
            }
        }
    }

    func saveOrigin(_ point: NSPoint) {
        guard point.x.isFinite, point.y.isFinite else { return }
        savedOrigin = point
        let defaults = UserDefaults.standard
        defaults.set(true, forKey: Keys.hasSavedOrigin)
        defaults.set(Double(point.x), forKey: Keys.originX)
        defaults.set(Double(point.y), forKey: Keys.originY)
    }

    func clearSavedOrigin() {
        savedOrigin = nil
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: Keys.hasSavedOrigin)
        defaults.removeObject(forKey: Keys.originX)
        defaults.removeObject(forKey: Keys.originY)
    }

    static func clampWidth(_ width: CGFloat) -> CGFloat {
        let screenMax = NSScreen.main?.visibleFrame.width ?? maxWidth
        let upper = max(minWidth, min(maxWidth, screenMax))
        guard width.isFinite else { return defaultWidth }
        return min(max(width, minWidth), upper)
    }
}

private final class DesktopLyricsPanel: NSPanel {
    var onMouseDownDrag: (() -> Void)?
    var onMouseUpDrag: (() -> Void)?

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        var rect = frameRect
        guard let targetScreen = screen ?? self.screen ?? NSScreen.main else {
            return rect
        }
        let bounds = targetScreen.frame
        if !bounds.isInfinite, !bounds.isNull,
           bounds.minX.isFinite, bounds.maxX.isFinite,
           bounds.minY.isFinite, bounds.maxY.isFinite,
           rect.width.isFinite, rect.height.isFinite {
            let maxX = bounds.maxX - rect.width
            if maxX >= bounds.minX {
                rect.origin.x = min(max(rect.origin.x, bounds.minX), maxX)
            } else {
                rect.origin.x = bounds.minX
            }

            let minVisibleHeight = min(rect.height, 40)
            rect.origin.y = min(
                max(rect.origin.y, bounds.minY - rect.height + minVisibleHeight),
                bounds.maxY - minVisibleHeight
            )
        }
        return rect
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            onMouseDownDrag?()
        }
        super.sendEvent(event)
        if event.type == .leftMouseUp {
            onMouseUpDrag?()
        }
    }
}

@MainActor
final class DesktopLyricsWindowController: NSObject, NSWindowDelegate {
    let settings = DesktopLyricsSettings()
    private var panel: DesktopLyricsPanel?
    private weak var boundModel: AppModel?
    private let topAnchorThreshold: CGFloat = 160
    private var isUserDragging = false

    var isShown: Bool { panel?.isVisible == true }

    func toggle(model: AppModel) {
        if isShown {
            hide()
        } else {
            show(model: model)
        }
    }

    func show(model: AppModel) {
        boundModel = model
        let panel = ensurePanel(model: model)
        settings.isVisible = true
        applyInteractionState()
        restoreOrClampFrame(for: panel)
        updateEdgeAnchor(for: panel)
        panel.orderFrontRegardless()
    }

    func hide() {
        persistCurrentFrame()
        settings.isVisible = false
        panel?.orderOut(nil)
    }

    func setLocked(_ locked: Bool) {
        settings.isLocked = locked
        applyInteractionState()
    }

    func setWidth(_ width: CGFloat) {
        let clamped = DesktopLyricsSettings.clampWidth(width)
        settings.panelWidth = clamped
        guard let panel else { return }
        var frame = panel.frame
        let centerX = frame.midX
        frame.size.width = clamped
        frame.origin.x = centerX - clamped / 2
        let clampedFrame = panel.constrainFrameRect(frame, to: panel.screen)
        panel.setFrame(clampedFrame, display: true, animate: false)
        settings.saveOrigin(clampedFrame.origin)
    }

    func resetPosition() {
        settings.clearSavedOrigin()
        settings.panelWidth = DesktopLyricsSettings.defaultWidth
        settings.alignment = .center

        guard let panel else { return }
        let screenFrame = currentScreenFrame(for: panel)
        let width = DesktopLyricsSettings.clampWidth(settings.panelWidth)
        let height = max(panel.frame.height, DesktopLyricsSettings.defaultHeight)
        let target = NSRect(
            x: screenFrame.midX - width / 2,
            y: screenFrame.minY + 72,
            width: width,
            height: height
        )
        let clamped = panel.constrainFrameRect(target, to: panel.screen)
        panel.setFrame(clamped, display: true, animate: false)
        settings.saveOrigin(clamped.origin)
        updateEdgeAnchor(for: panel)
    }

    private func currentScreenFrame(for panel: NSPanel) -> NSRect {
        panel.screen?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    }

    private func restoreOrClampFrame(for panel: DesktopLyricsPanel) {
        let screenFrame = currentScreenFrame(for: panel)
        let width = DesktopLyricsSettings.clampWidth(settings.panelWidth)
        let height = max(panel.frame.height, DesktopLyricsSettings.defaultHeight)

        let origin: NSPoint
        if let saved = settings.savedOrigin, isOriginOnAnyScreen(saved, size: NSSize(width: width, height: height)) {
            origin = saved
        } else {
            origin = NSPoint(x: screenFrame.midX - width / 2, y: screenFrame.minY + 72)
        }

        let target = NSRect(origin: origin, size: NSSize(width: width, height: height))
        let screen = screenContaining(origin: origin) ?? panel.screen ?? NSScreen.main
        let clamped = panel.constrainFrameRect(target, to: screen)
        panel.setFrame(clamped, display: true, animate: false)
        settings.saveOrigin(clamped.origin)
    }

    private func screenContaining(origin: NSPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(origin) }
    }

    private func isOriginOnAnyScreen(_ origin: NSPoint, size: NSSize) -> Bool {
        let rect = NSRect(origin: origin, size: size)
        return NSScreen.screens.contains { screen in
            screen.frame.intersects(rect)
        }
    }

    private func updateEdgeAnchor(for panel: NSPanel) {
        let screenFrame = currentScreenFrame(for: panel)
        let distanceFromTop = screenFrame.maxY - panel.frame.maxY
        settings.isNearTop = distanceFromTop <= topAnchorThreshold
    }

    private func persistCurrentFrame() {
        guard let panel else { return }
        settings.saveOrigin(panel.frame.origin)
    }

    private func applyInteractionState() {
        guard let panel else { return }
        panel.ignoresMouseEvents = settings.isLocked
        panel.isMovable = !settings.isLocked
        panel.isMovableByWindowBackground = !settings.isLocked
    }

    private func ensurePanel(model: AppModel) -> DesktopLyricsPanel {
        if let panel { return panel }

        let content = DesktopLyricsView(
            settings: settings,
            onToggleLock: { [weak self] in
                guard let self else { return }
                self.setLocked(!self.settings.isLocked)
            },
            onClose: { [weak self] in
                self?.hide()
            }
        )
        .environment(model.player)
        .environment(model.library)
        .environment(\.lyricsStore, model.lyrics)
        .environment(\.languageManager, model.language)
        .environment(\.locale, model.language.effectiveLocale)
        .applyTheme(model.theme)

        let hosting = NSHostingController(rootView: content)
        hosting.sizingOptions = [.preferredContentSize]

        let initialWidth = DesktopLyricsSettings.clampWidth(settings.panelWidth)
        let panel = DesktopLyricsPanel(
            contentRect: NSRect(x: 0, y: 0, width: initialWidth, height: DesktopLyricsSettings.defaultHeight),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.identifier = NSUserInterfaceItemIdentifier("desktop-lyrics")
        panel.contentViewController = hosting
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isMovable = true
        panel.isMovableByWindowBackground = true
        panel.delegate = self
        panel.onMouseDownDrag = { [weak self] in
            self?.isUserDragging = true
        }
        panel.onMouseUpDrag = { [weak self] in
            guard let self else { return }
            self.isUserDragging = false
            self.persistCurrentFrame()
            if let panel = self.panel {
                self.updateEdgeAnchor(for: panel)
            }
        }
        restoreOrClampFrame(for: panel)
        updateEdgeAnchor(for: panel)
        self.panel = panel
        return panel
    }

    func windowDidMove(_ notification: Notification) {
        guard let panel else { return }
        updateEdgeAnchor(for: panel)
        if !isUserDragging {
            settings.saveOrigin(panel.frame.origin)
        }
    }
}
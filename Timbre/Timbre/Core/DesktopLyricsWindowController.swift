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
  var isHoveringWhenLocked: Bool = false
  var fontSize: CGFloat {
    didSet {
      let safe = Self.sanitizeFontSize(fontSize)
      if !fontSize.isFinite || abs(fontSize - safe) > 0.001 {
        fontSize = safe
        return
      }
      UserDefaults.standard.set(Double(safe), forKey: Keys.fontSize)
    }
  }
  var showTranslation: Bool {
    didSet { UserDefaults.standard.set(showTranslation, forKey: Keys.showTranslation) }
  }
  var panelWidth: CGFloat {
    didSet {
      let clamped = Self.clampWidth(panelWidth)
      if !panelWidth.isFinite || abs(panelWidth - clamped) > 0.001 {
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
    self.fontSize = Self.sanitizeFontSize(CGFloat(savedSize))

    self.showTranslation = defaults.object(forKey: Keys.showTranslation) as? Bool ?? true

    let savedWidth =
      defaults.object(forKey: Keys.panelWidth) as? Double ?? Double(Self.defaultWidth)
    self.panelWidth = Self.clampWidth(CGFloat(savedWidth))

    if let rawAlign = defaults.string(forKey: Keys.alignment),
      let parsed = DesktopLyricsAlignment(rawValue: rawAlign)
    {
      self.alignment = parsed
    } else {
      self.alignment = .center
    }

    if let rawAnim = defaults.string(forKey: Keys.animation),
      let parsedAnim = DesktopLyricsAnimation(rawValue: rawAnim)
    {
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

  static func sanitizeFontSize(_ size: CGFloat) -> CGFloat {
    guard size.isFinite else { return 26 }
    return min(max(size, 16), 54)
  }

  static func maxAllowedWidth(for screen: NSScreen? = nil) -> CGFloat {
    let candidates = [screen?.visibleFrame.width, NSScreen.main?.visibleFrame.width]
      .compactMap { $0 }
      .filter { $0.isFinite && $0 > minWidth }
    let screenMax = candidates.min() ?? maxWidth
    return max(minWidth, min(maxWidth, screenMax))
  }

  static func clampWidth(_ width: CGFloat, screen: NSScreen? = nil) -> CGFloat {
    guard width.isFinite else { return defaultWidth }
    let upper = maxAllowedWidth(for: screen)
    return min(max(width, minWidth), upper)
  }
}

private final class DesktopLyricsPanel: NSPanel {
  var isDragLocked: Bool = false
  var onMouseDownDrag: (() -> Void)?
  var onMouseUpDrag: (() -> Void)?

  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }

  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
    var rect = frameRect
    guard rect.width.isFinite, rect.height.isFinite,
      rect.origin.x.isFinite, rect.origin.y.isFinite
    else {
      return NSRect(
        x: 0,
        y: 0,
        width: DesktopLyricsSettings.defaultWidth,
        height: DesktopLyricsSettings.defaultHeight
      )
    }
    rect.size.width = max(DesktopLyricsSettings.minWidth, rect.size.width)
    rect.size.height = max(40, rect.size.height)

    guard let targetScreen = screen ?? self.screen ?? NSScreen.main else {
      return rect
    }
    let fullBounds = targetScreen.frame
    let visibleBounds = targetScreen.visibleFrame
    if !fullBounds.isInfinite, !fullBounds.isNull,
      !visibleBounds.isInfinite, !visibleBounds.isNull,
      fullBounds.minX.isFinite, fullBounds.maxX.isFinite,
      fullBounds.minY.isFinite, fullBounds.maxY.isFinite,
      visibleBounds.minY.isFinite, visibleBounds.maxY.isFinite
    {
      let maxX = fullBounds.maxX - rect.width
      if maxX >= fullBounds.minX {
        rect.origin.x = min(max(rect.origin.x, fullBounds.minX), maxX)
      } else {
        rect.origin.x = fullBounds.minX
      }

      let minY = fullBounds.minY
      let maxY = visibleBounds.maxY - rect.height
      rect.origin.y =
        maxY >= minY
        ? min(max(rect.origin.y, minY), maxY)
        : minY

      let minTopY = visibleBounds.minY + 24
      if rect.maxY < minTopY {
        rect.origin.y = max(minY, minTopY - rect.height)
      }
    }
    return rect
  }

  override func sendEvent(_ event: NSEvent) {
    if event.type == .leftMouseDown {
      onMouseDownDrag?()
      super.sendEvent(event)
      if !isDragLocked, !ignoresMouseEvents, shouldInitiateWindowDrag(for: event) {
        performDrag(with: event)
        finishDragAfterPerformDrag()
      }
      return
    }
    super.sendEvent(event)
    if event.type == .leftMouseUp {
      onMouseUpDrag?()
    }
  }

  private func shouldInitiateWindowDrag(for event: NSEvent) -> Bool {
    guard let contentView = contentView else { return true }
    let localPoint = contentView.convert(event.locationInWindow, from: nil)
    guard let hitView = contentView.hitTest(localPoint) else { return true }
    var current: NSView? = hitView
    while let view = current {
      if view is NSControl {
        return false
      }
      current = view.superview
    }
    return true
  }

  private func finishDragAfterPerformDrag() {
    DispatchQueue.main.async { [weak self] in
      self?.onMouseUpDrag?()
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
  private var isApplyingFrame = false
  private var pendingWidth: CGFloat?
  private var widthApplyScheduled = false
  private var anchorOrigin: NSPoint?
  private var anchorMaxY: CGFloat?
  private var lastFrameHeight: CGFloat = DesktopLyricsSettings.defaultHeight
  private var frameSaveSuppressTask: DispatchWorkItem?
  private var globalMouseMonitor: Any?
  private var localMouseMonitor: Any?
  private var hoverPollTimer: DispatchSourceTimer?

  var isShown: Bool { panel?.isVisible == true }

  deinit {
    if let globalMouseMonitor {
      NSEvent.removeMonitor(globalMouseMonitor)
    }
    if let localMouseMonitor {
      NSEvent.removeMonitor(localMouseMonitor)
    }
    hoverPollTimer?.cancel()
    frameSaveSuppressTask?.cancel()
  }

  private func suppressWindowMoveSave(for duration: TimeInterval = 0.6) {
    frameSaveSuppressTask?.cancel()
    isApplyingFrame = true
    let work = DispatchWorkItem { [weak self] in
      self?.isApplyingFrame = false
    }
    frameSaveSuppressTask = work
    DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
  }

  private func pinOriginToSavedAnchor(for panel: DesktopLyricsPanel) {
    guard let targetOrigin = anchorOrigin ?? settings.savedOrigin else { return }
    let screen = screenContaining(origin: targetOrigin) ?? panel.screen ?? NSScreen.main
    let visibleMaxY = screen?.visibleFrame.maxY ?? panel.frame.maxY

    var candidate = NSRect(origin: targetOrigin, size: panel.frame.size)
    if settings.isNearTop, let topEdge = anchorMaxY {
      candidate.origin.y = min(topEdge, visibleMaxY) - panel.frame.height
    }

    let clamped = panel.constrainFrameRect(candidate, to: screen)
    let outOfBoundsX =
      panel.frame.minX < (screen?.frame.minX ?? panel.frame.minX)
      || panel.frame.maxX > (screen?.frame.maxX ?? panel.frame.maxX)
    let outOfBoundsY = panel.frame.maxY > visibleMaxY + 1

    let dx = clamped.origin.x - panel.frame.origin.x
    let dy = clamped.origin.y - panel.frame.origin.y
    guard outOfBoundsX || outOfBoundsY || abs(dx) > 1 || abs(dy) > 1 else { return }

    suppressWindowMoveSave(for: 0.25)
    panel.setFrameOrigin(NSPoint(x: clamped.origin.x, y: clamped.origin.y))
  }

  func restoreIfNeeded(model: AppModel) {
    boundModel = model
    guard settings.isVisible else { return }
    let panel = ensurePanel(model: model)
    settings.isHoveringWhenLocked = false
    restoreOrClampFrame(for: panel)
    updateEdgeAnchor(for: panel)
    updateHoverMonitors()
    applyInteractionState()
    panel.orderFrontRegardless()
    if settings.isLocked {
      refreshLockedHoverState()
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self, weak panel] in
      guard let self, let panel, self.isShown, !self.isUserDragging else { return }
      self.pinOriginToSavedAnchor(for: panel)
      self.updateEdgeAnchor(for: panel)
    }
  }

  func refreshHoverStateIfNeeded() {
    guard isShown, settings.isLocked else { return }
    updateHoverMonitors()
    refreshLockedHoverState()
  }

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
    settings.isHoveringWhenLocked = false
    restoreOrClampFrame(for: panel)
    updateEdgeAnchor(for: panel)
    updateHoverMonitors()
    applyInteractionState()
    panel.orderFrontRegardless()
    if settings.isLocked {
      refreshLockedHoverState()
    }
  }

  func hide() {
    frameSaveSuppressTask?.cancel()
    isApplyingFrame = false
    pendingWidth = nil
    widthApplyScheduled = false
    persistCurrentFrame()
    settings.isVisible = false
    settings.isHoveringWhenLocked = false
    removeHoverMonitors()
    panel?.orderOut(nil)
  }

  func setLocked(_ locked: Bool) {
    settings.isLocked = locked
    settings.isHoveringWhenLocked = false
    updateHoverMonitors()
    applyInteractionState()
    if locked {
      refreshLockedHoverState()
    }
  }

  func setWidth(_ width: CGFloat) {
    let clamped = DesktopLyricsSettings.clampWidth(width, screen: panel?.screen)
    settings.panelWidth = clamped
    guard panel != nil else { return }
    pendingWidth = clamped
    scheduleWidthApplyIfNeeded()
  }

  private func scheduleWidthApplyIfNeeded() {
    guard !widthApplyScheduled else { return }
    widthApplyScheduled = true
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.widthApplyScheduled = false
      guard let targetWidth = self.pendingWidth, let panel = self.panel else { return }
      self.pendingWidth = nil
      self.applyPanelWidthNow(targetWidth, to: panel)
    }
  }

  private func applyPanelWidthNow(_ clamped: CGFloat, to panel: DesktopLyricsPanel) {
    guard !isApplyingFrame else {
      pendingWidth = clamped
      scheduleWidthApplyIfNeeded()
      return
    }
    var frame = panel.frame
    guard abs(frame.width - clamped) > 0.5 else { return }
    let centerX = frame.midX
    frame.size.width = clamped
    frame.origin.x = centerX - clamped / 2
    let clampedFrame = panel.constrainFrameRect(frame, to: panel.screen)
    suppressWindowMoveSave(for: 0.25)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    panel.setFrame(clampedFrame, display: true, animate: false)
    CATransaction.commit()
    anchorOrigin = clampedFrame.origin
    anchorMaxY = clampedFrame.maxY
    settings.saveOrigin(clampedFrame.origin)
  }

  func resetPosition() {
    settings.clearSavedOrigin()
    anchorOrigin = nil
    anchorMaxY = nil
    pendingWidth = nil
    settings.panelWidth = DesktopLyricsSettings.defaultWidth
    settings.alignment = .center

    guard let panel else { return }
    let screenFrame = currentScreenFrame(for: panel)
    let width = DesktopLyricsSettings.clampWidth(settings.panelWidth, screen: panel.screen)
    let height = panel.frame.height > 10 ? panel.frame.height : DesktopLyricsSettings.defaultHeight
    let target = NSRect(
      x: screenFrame.midX - width / 2,
      y: screenFrame.minY + 72,
      width: width,
      height: height
    )
    let clamped = panel.constrainFrameRect(target, to: panel.screen)
    suppressWindowMoveSave()
    panel.setFrame(clamped, display: true, animate: false)
    anchorOrigin = clamped.origin
    anchorMaxY = clamped.maxY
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
    let width = DesktopLyricsSettings.clampWidth(settings.panelWidth, screen: panel.screen)
    let height = panel.frame.height > 10 ? panel.frame.height : DesktopLyricsSettings.defaultHeight

    let origin: NSPoint
    if let saved = settings.savedOrigin,
      isOriginOnAnyScreen(saved, size: NSSize(width: width, height: height))
    {
      origin = saved
    } else {
      origin = NSPoint(x: screenFrame.midX - width / 2, y: screenFrame.minY + 72)
    }
    anchorOrigin = origin

    let target = NSRect(origin: origin, size: NSSize(width: width, height: height))
    let screen = screenContaining(origin: origin) ?? panel.screen ?? NSScreen.main
    let clamped = panel.constrainFrameRect(target, to: screen)
    anchorMaxY = min(clamped.maxY, screenFrame.maxY)
    lastFrameHeight = clamped.height

    suppressWindowMoveSave()
    panel.setFrame(clamped, display: true, animate: false)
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
    anchorOrigin = panel.frame.origin
    anchorMaxY = min(panel.frame.maxY, currentScreenFrame(for: panel).maxY)
    lastFrameHeight = panel.frame.height
    settings.saveOrigin(panel.frame.origin)
  }

  private func applyInteractionState() {
    guard let panel else { return }
    let locked = settings.isLocked
    panel.isDragLocked = locked
    panel.isMovable = !locked
    panel.isMovableByWindowBackground = !locked
    panel.ignoresMouseEvents = locked && !settings.isHoveringWhenLocked
  }

  private func updateHoverMonitors() {
    let needsMonitor = isShown && settings.isLocked
    if !needsMonitor {
      removeHoverMonitors()
      settings.isHoveringWhenLocked = false
      return
    }

    if globalMouseMonitor == nil && localMouseMonitor == nil {
      let handler: (NSEvent) -> Void = { [weak self] _ in
        DispatchQueue.main.async {
          self?.refreshLockedHoverState()
        }
      }
      globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(
        matching: [.mouseMoved, .leftMouseDragged, .otherMouseDragged],
        handler: handler
      )
      localMouseMonitor = NSEvent.addLocalMonitorForEvents(
        matching: [.mouseMoved, .leftMouseDragged, .otherMouseDragged]
      ) { [weak self] event in
        DispatchQueue.main.async {
          self?.refreshLockedHoverState()
        }
        return event
      }
    }

    if hoverPollTimer == nil {
      let timer = DispatchSource.makeTimerSource(queue: .main)
      timer.schedule(deadline: .now() + 0.15, repeating: 0.15, leeway: .milliseconds(50))
      timer.setEventHandler { [weak self] in
        MainActor.assumeIsolated {
          self?.refreshLockedHoverState()
        }
      }
      timer.resume()
      hoverPollTimer = timer
    }
  }

  private func removeHoverMonitors() {
    if let globalMouseMonitor {
      NSEvent.removeMonitor(globalMouseMonitor)
      self.globalMouseMonitor = nil
    }
    if let localMouseMonitor {
      NSEvent.removeMonitor(localMouseMonitor)
      self.localMouseMonitor = nil
    }
    hoverPollTimer?.cancel()
    hoverPollTimer = nil
  }

  private func refreshLockedHoverState() {
    guard let panel, isShown, settings.isLocked else {
      if settings.isHoveringWhenLocked {
        settings.isHoveringWhenLocked = false
        applyInteractionState()
      }
      return
    }
    let mouse = NSEvent.mouseLocation
    let hitRect = panel.frame.insetBy(dx: -8, dy: -8)
    let hovering = hitRect.contains(mouse)
    if hovering != settings.isHoveringWhenLocked {
      settings.isHoveringWhenLocked = hovering
      applyInteractionState()
    }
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
      contentRect: NSRect(
        x: 0, y: 0, width: initialWidth, height: DesktopLyricsSettings.defaultHeight),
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

  func windowDidResize(_ notification: Notification) {
    guard let panel else { return }
    let newHeight = panel.frame.height
    guard newHeight.isFinite, newHeight > 0 else { return }
    let heightDelta = newHeight - lastFrameHeight
    lastFrameHeight = newHeight

    updateEdgeAnchor(for: panel)

    if !isUserDragging && !isApplyingFrame && !widthApplyScheduled && settings.isNearTop
      && abs(heightDelta) > 0.5
    {
      let screenFrame = currentScreenFrame(for: panel)
      let targetMaxY = min(anchorMaxY ?? panel.frame.maxY, screenFrame.maxY)
      let targetOriginY = max(screenFrame.minY, targetMaxY - newHeight)
      if abs(panel.frame.origin.y - targetOriginY) > 0.5 {
        suppressWindowMoveSave(for: 0.2)
        DispatchQueue.main.async { [weak self, weak panel] in
          guard let self, let panel, !self.isUserDragging else { return }
          panel.setFrameOrigin(NSPoint(x: panel.frame.origin.x, y: targetOriginY))
        }
      }
    }
  }

  func windowDidMove(_ notification: Notification) {
    guard let panel else { return }
    updateEdgeAnchor(for: panel)
    if isUserDragging && !isApplyingFrame {
      persistCurrentFrame()
    }
  }
}

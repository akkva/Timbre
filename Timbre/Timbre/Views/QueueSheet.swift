import AppKit
import SwiftUI

private enum QueuePlatformColors {
  static var background: Color {
    Color(nsColor: .windowBackgroundColor)
  }

  static var groupedCardBackground: Color {
    Color(nsColor: .controlBackgroundColor)
  }
}

private struct QueueInlineNavTitleModifier: ViewModifier {
  func body(content: Content) -> some View {
    content
  }
}

private struct QueueSheetDetentsModifier: ViewModifier {
  func body(content: Content) -> some View {
    content
  }
}

private struct HorizontalWheelScrollModifier: NSViewRepresentable {
  let onVerticalWheelDelta: (CGFloat, NSScrollView?) -> Void

  func makeNSView(context: Context) -> NSView {
    let view = WheelCatcherNSView()
    view.onVerticalWheelDelta = onVerticalWheelDelta
    return view
  }

  func updateNSView(_ nsView: NSView, context: Context) {
    if let wheelView = nsView as? WheelCatcherNSView {
      wheelView.onVerticalWheelDelta = onVerticalWheelDelta
    }
  }

  private final class WheelCatcherNSView: NSView {
    var onVerticalWheelDelta: ((CGFloat, NSScrollView?) -> Void)?
    private var monitor: Any?

    override func hitTest(_ point: NSPoint) -> NSView? {
      return nil
    }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      removeMonitor()
      guard window != nil else { return }

      monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
        guard let self, let window = self.window, event.window == window else {
          return event
        }
        let localPoint = self.convert(event.locationInWindow, from: nil)
        guard self.bounds.contains(localPoint) else {
          return event
        }

        if abs(event.scrollingDeltaX) > 0.01 {
          return event
        }

        let vertical = event.scrollingDeltaY != 0 ? event.scrollingDeltaY : event.deltaY
        if abs(vertical) > 0.01 {
          let scrollView = self.findEnclosingScrollView()
          self.onVerticalWheelDelta?(vertical, scrollView)
          return nil
        }
        return event
      }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
      if newWindow == nil {
        removeMonitor()
      }
      super.viewWillMove(toWindow: newWindow)
    }

    deinit {
      removeMonitor()
    }

    private func removeMonitor() {
      if let monitor {
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
      }
    }

    private func findEnclosingScrollView() -> NSScrollView? {
      var current: NSView? = self.superview
      while let view = current {
        if let sv = view as? NSScrollView {
          return sv
        }
        if let found = Self.findFirstScrollView(in: view) {
          return found
        }
        current = view.superview
      }
      return nil
    }

    private static func findFirstScrollView(in root: NSView) -> NSScrollView? {
      for subview in root.subviews {
        if let sv = subview as? NSScrollView {
          return sv
        }
        if let found = findFirstScrollView(in: subview) {
          return found
        }
      }
      return nil
    }
  }
}

struct QueuesView: View {
  var embeddedInInspector: Bool = true
  var isFullPlayerInspector: Bool = false
  var isMiniPlayerInspector: Bool = false
  var usesNeutralAccent: Bool = false
  var autoScrollToPlayingTrack: Bool = true
  var showsToolbarActions: Bool = true
  var allowsSubtitleNavigation: Bool = true
  var rowContextMenuOptions: QueueRowContextMenuOptions = .all
  var onDone: (() -> Void)? = nil

  @Environment(PlayerController.self) private var player: PlayerController?
  @Environment(LibraryStore.self) private var library: LibraryStore?
  @Environment(QueueStore.self) private var queues: QueueStore?

  var body: some View {
    if let player, let library, let queues {
      QueuesContentView(
        player: player,
        library: library,
        queues: queues,
        embeddedInInspector: embeddedInInspector,
        isFullPlayerInspector: isFullPlayerInspector,
        isMiniPlayerInspector: isMiniPlayerInspector,
        usesNeutralAccent: usesNeutralAccent,
        autoScrollToPlayingTrack: autoScrollToPlayingTrack,
        showsToolbarActions: showsToolbarActions,
        allowsSubtitleNavigation: allowsSubtitleNavigation,
        rowContextMenuOptions: rowContextMenuOptions,
        onDone: onDone
      )
    } else {
      ProgressView()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(L10n.tr("Queues"))
        .modifier(QueueInlineNavTitleModifier())
    }
  }
}

private struct QueuesContentView: View {
  private static let rowInsets = EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 10)

  let player: PlayerController
  let library: LibraryStore
  let queues: QueueStore
  var embeddedInInspector: Bool = true
  var isFullPlayerInspector: Bool = false
  var isMiniPlayerInspector: Bool = false
  var usesNeutralAccent: Bool = false
  var autoScrollToPlayingTrack: Bool = true
  var showsToolbarActions: Bool = true
  var allowsSubtitleNavigation: Bool = true
  var rowContextMenuOptions: QueueRowContextMenuOptions = .all
  var onDone: (() -> Void)? = nil

  @Environment(\.languageManager) private var languageManager
  @Environment(\.themeManager) private var themeManager
  @Environment(\.toastManager) private var toastManager
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var renaming: PlayQueue?
  @State private var clearingQueue: PlayQueue?
  @State private var showQueueSwitcher = false
  @State private var reorderFeedbackTrigger = 0
  @State private var deleteFeedbackTrigger = 0
  @State private var previewTrackIDs: [String]?
  @State private var activeDragTrackID: String?
  @State private var isManualScrolling = false
  @State private var isReturnButtonVisible = false
  @State private var scrollButtonShowTask: Task<Void, Never>?
  @State private var scrollButtonHideTask: Task<Void, Never>?

  var body: some View {
    let canDeleteQueues = !queues.queues.isEmpty
    let viewed = queues.viewed
    let usesBorderlessInspectorStyle = isFullPlayerInspector || isMiniPlayerInspector

    VStack(spacing: 0) {
      pinnedQueueHeader(canDeleteQueues: canDeleteQueues, viewed: viewed)
      if !usesBorderlessInspectorStyle {
        AppDivider(preset: .section())
      }
      queueTrackList(viewed: viewed)
        .mask {
          if usesBorderlessInspectorStyle {
            VStack(spacing: 0) {
              LinearGradient(
                colors: [.clear, .black],
                startPoint: .top,
                endPoint: .bottom
              )
              .frame(height: isMiniPlayerInspector ? 16 : 24)

              Color.black

              if isFullPlayerInspector {
                LinearGradient(
                  colors: [.black, .clear],
                  startPoint: .top,
                  endPoint: .bottom
                )
                .frame(height: 60)
              }
            }
          } else {
            Color.black
          }
        }
    }
    .background(containerBackground)
    .navigationTitle(L10n.tr("Queues"))
    .modifier(QueueInlineNavTitleModifier())
    .toolbar {
      if showsToolbarActions && !isFullPlayerInspector {
        ToolbarItemGroup(placement: .automatic) {
          Button(L10n.tr("Clear This Queue"), systemImage: "eraser") {
            clearingQueue = viewed
          }
          .disabled(viewed?.trackIDs.isEmpty ?? true)
          .help(L10n.tr("Clear This Queue"))

          Button(L10n.tr("Delete Queue"), systemImage: "trash", role: .destructive) {
            if let viewed {
              deleteQueue(viewed)
            }
          }
          .disabled(viewed == nil)
          .help(viewed != nil ? L10n.tr("Delete Queue") : L10n.tr("No queue selected"))
        }
      }
    }
    .confirmationDialog(
      L10n.tr(
        "Remove every song from “%@”?", clearingQueue.map { L10n.displayQueueName($0.name) } ?? ""),
      isPresented: Binding(get: { clearingQueue != nil }, set: { if !$0 { clearingQueue = nil } }),
      titleVisibility: .visible,
      presenting: clearingQueue
    ) { target in
      Button(L10n.tr("Clear Queue"), role: .destructive) {
        clearQueueWithUndo(target)
      }
      Button(L10n.tr("Cancel"), role: .cancel) {}
    }
    .sheet(isPresented: $showQueueSwitcher) {
      QueueSwitcherSheet(
        player: player,
        library: library,
        queues: queues
      )
      .environment(\.languageManager, languageManager)
      .environment(\.locale, languageManager.effectiveLocale)
      .environment(\.toastManager, toastManager)
      .applyTheme(themeManager)
      .modifier(QueueSheetDetentsModifier())
    }
    .sheet(item: $renaming) { queue in
      NamePromptSheet(
        title: L10n.tr("Rename Queue"),
        subtitle: L10n.tr("Choose a new name for this queue."),
        placeholder: L10n.tr("Queue name"),
        confirmLabel: L10n.tr("Rename"),
        systemImage: "list.bullet",
        initialName: queue.name,
        prefersDark: isFullPlayerInspector
      ) { trimmed in
        queues.rename(queue.id, to: trimmed)
      }
      .environment(\.languageManager, languageManager)
      .environment(\.locale, languageManager.effectiveLocale)
      .environment(\.colorScheme, isFullPlayerInspector ? .dark : colorScheme)
      .applyTheme(themeManager)
    }
  }

  private var usesTransparentSurface: Bool {
    themeManager.hasCustomBackdrop || embeddedInInspector
  }

  private var chipAccentColor: Color? {
    (isFullPlayerInspector || isMiniPlayerInspector || usesNeutralAccent) ? nil : themeManager.accentColor
  }

  private var containerBackground: Color {
    .clear
  }

  @ViewBuilder
  private func pinnedQueueHeader(canDeleteQueues: Bool, viewed: PlayQueue?) -> some View {
    let isAudioPlaying = player.isPlaying

    ScrollViewReader { proxy in
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 8) {
          ForEach(queues.queues) { queue in
            let isViewedChip = queue.id == viewed?.id
            let isPlayingChip = queue.id == queues.playingQueueID
            QueueChipView(
              queue: queue,
              isViewed: isViewedChip,
              isPlayingQueue: isPlayingChip,
              isAudioPlaying: isAudioPlaying,
              usesTransparentSurface: usesTransparentSurface,
              canDelete: canDeleteQueues,
              accentColor: chipAccentColor,
              onSelect: { queues.selectViewedQueue(queue.id) },
              onRename: { renaming = queue },
              onClear: { clearingQueue = queue },
              onDelete: { deleteQueue(queue) }
            )
            .id(queue.id)
          }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 2)
      }
      .background {
        HorizontalWheelScrollModifier { verticalDelta, scrollView in
          scrollHorizontally(scrollView, deltaY: verticalDelta)
        }
        .allowsHitTesting(false)
      }
      .mask {
        HStack(spacing: 0) {
          LinearGradient(
            colors: [.clear, .black],
            startPoint: .leading,
            endPoint: .trailing
          )
          .frame(width: 12)

          Color.black

          LinearGradient(
            colors: [.black, .clear],
            startPoint: .leading,
            endPoint: .trailing
          )
          .frame(width: 12)
        }
      }
      .onChange(of: queues.viewedQueueID) { _, newID in
        guard let newID else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
          proxy.scrollTo(newID, anchor: .center)
        }
      }
    }
    .frame(maxWidth: .infinity)
    .padding(.top, 8)
    .padding(.bottom, 10)
    .background(Color.clear)
  }

  private func scrollHorizontally(_ scrollView: NSScrollView?, deltaY: CGFloat) {
    guard let scrollView, let docView = scrollView.documentView else { return }
    let clipView = scrollView.contentView
    let visibleWidth = clipView.bounds.width
    let contentWidth = docView.bounds.width
    let maxOffsetX = max(0, contentWidth - visibleWidth)

    let currentX = clipView.bounds.origin.x
    let targetX = min(maxOffsetX, max(0, currentX - deltaY * 2.5))
    guard abs(targetX - currentX) > 0.01 else { return }

    clipView.scroll(to: NSPoint(x: targetX, y: clipView.bounds.origin.y))
    scrollView.reflectScrolledClipView(clipView)
  }

  @ViewBuilder
  private func queueTrackList(viewed: PlayQueue?) -> some View {
    if let viewed {
      let displayedIDs = previewTrackIDs ?? viewed.trackIDs
      let isViewingPlayingQueue = viewed.id == queues.playingQueueID
      let isAudioPlaying = player.isPlaying
      let activeTrackID: String? = {
        guard isViewingPlayingQueue,
          let currentIndex = viewed.currentIndex,
          viewed.trackIDs.indices.contains(currentIndex)
        else { return nil }
        return viewed.trackIDs[currentIndex]
      }()
      let activeTrackIndex: Int? = activeTrackID.flatMap { id in displayedIDs.firstIndex(of: id) }

      if displayedIDs.isEmpty {
        VStack(spacing: 10) {
          Image(systemName: "music.note.list")
            .font(.system(size: 32, weight: .light))
            .foregroundStyle(.secondary)
          Text(L10n.tr("This queue is empty. Tap a song in your library to fill it."))
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.clear)
      } else {
        let queueID = viewed.id
        let scopeID = "queue-\(queueID.uuidString)"
        let useNeutralTint = usesNeutralAccent || isFullPlayerInspector
        let lastIndex = displayedIDs.count - 1

        ScrollViewReader { proxy in
          let baseScroll = ScrollView {
            LazyVStack(spacing: 0) {
              ForEach(Array(displayedIDs.enumerated()), id: \.element) { index, id in
                let isRowActive = activeTrackIndex == index
                let track = library.track(id)
                let available = track.map { library.isAvailable($0) } ?? false
                let rowNeutralActiveColor: Color? =
                  useNeutralTint ? Color.primary.opacity(0.9) : nil

                QueueTrackRowContainer(
                  index: index,
                  trackID: id,
                  queueID: queueID,
                  scopeID: scopeID,
                  track: track,
                  isActive: isRowActive,
                  isPlayingTrack: isRowActive ? isAudioPlaying : false,
                  isAvailable: available,
                  isFullPlayerInspector: isFullPlayerInspector,
                  isMiniPlayerInspector: isMiniPlayerInspector,
                  useNeutralTint: useNeutralTint,
                  neutralActiveColor: rowNeutralActiveColor,
                  chipAccentColor: chipAccentColor,
                  showsBottomDivider: index < lastIndex,
                  allowsSubtitleNavigation: allowsSubtitleNavigation,
                  contextMenuOptions: rowContextMenuOptions,
                  rowInsets: Self.rowInsets,
                  onTap: {
                    let actualIndex = viewed.trackIDs.firstIndex(of: id) ?? index
                    player.playTrack(inQueue: queueID, at: actualIndex)
                  },
                  onArtworkTap: {
                    let actualIndex = viewed.trackIDs.firstIndex(of: id) ?? index
                    if isRowActive {
                      player.togglePlayPause()
                    } else {
                      isManualScrolling = false
                      isReturnButtonVisible = false
                      scrollButtonShowTask?.cancel()
                      scrollButtonHideTask?.cancel()
                      player.playTrack(inQueue: queueID, at: actualIndex)
                    }
                  },
                  onDragStart: { draggedID in
                    activeDragTrackID = draggedID
                    if previewTrackIDs == nil {
                      previewTrackIDs = viewed.trackIDs
                    }
                  },
                  onHoverMove: { targetIndex in
                    handleHoverMove(to: targetIndex, baseIDs: viewed.trackIDs)
                  },
                  onMove: { from, to in
                    commitMove(from: from, to: to, inQueue: queueID, baseIDs: viewed.trackIDs)
                  },
                  onRemove: {
                    let actualIndex = viewed.trackIDs.firstIndex(of: id) ?? index
                    removeQueueTrack(at: actualIndex, inQueue: queueID)
                  },
                  onPlayNext: {
                    player.playNext([id])
                    toastManager.show(
                      L10n.tr("Playing next"),
                      systemImage: "text.line.first.and.arrowtriangle.forward")
                  }
                )
                .id(id)
              }
            }
            .animation(.snappy(duration: 0.22), value: displayedIDs)
            .padding(.top, isMiniPlayerInspector ? 6 : 4)
            .padding(.bottom, isFullPlayerInspector ? 60 : 4)
          }
          .scrollContentBackground(.hidden)
          .hiddenScrollBackgroundIfThemed(themeManager)
          .background(Color.clear)

          let trackedScroll = Group {
            baseScroll.onScrollPhaseChange { _, newPhase in
              if newPhase == .interacting || newPhase == .decelerating {
                beginManualScrollGrace(activeTrackID: activeTrackID, proxy: proxy)
              }
            }
          }

          ZStack(alignment: .bottomTrailing) {
            trackedScroll
              .onAppear {
                isManualScrolling = false
                isReturnButtonVisible = false
                scrollButtonShowTask?.cancel()
                scrollButtonHideTask?.cancel()
                if autoScrollToPlayingTrack, activeDragTrackID == nil, let targetID = activeTrackID
                {
                  scheduleScrollToTrack(targetID, using: proxy, animated: false)
                }
              }
              .onDisappear {
                scrollButtonShowTask?.cancel()
                scrollButtonHideTask?.cancel()
              }

            if isReturnButtonVisible, let targetID = activeTrackID, previewTrackIDs == nil {
              Button {
                locateCurrentTrack(in: targetID, using: proxy)
              } label: {
                Image(systemName: "arrow.uturn.backward")
                  .font(.subheadline.weight(.semibold))
                  .foregroundStyle(Color.primary)
                  .frame(width: 36, height: 36)
                  .contentShape(Circle())
                  .applyQueueReturnCircleGlass(
                    accentColor: chipAccentColor ?? themeManager.accentColor)
              }
              .buttonStyle(.plain)
              .accessibilityLabel(L10n.tr("Return to current song"))
              .help(L10n.tr("Return to current song"))
              .frame(maxWidth: .infinity, alignment: .center)
              .padding(.bottom, isFullPlayerInspector ? 74 : 46)
              .transition(TimbreMotion.overlayBottomTransition(reduceMotion: reduceMotion))
              .zIndex(10)
            }
          }
          .animation(
            TimbreMotion.viewSwitch(reduceMotion: reduceMotion), value: isReturnButtonVisible
          )
          .onChange(of: viewed.trackIDs) { _, newIDs in
            if activeDragTrackID == nil {
              previewTrackIDs = nil
            } else if previewTrackIDs == nil {
              previewTrackIDs = newIDs
            }
          }
          .onChange(of: activeTrackID) { _, newID in
            guard autoScrollToPlayingTrack, !isManualScrolling, activeDragTrackID == nil,
              let targetID = newID
            else {
              return
            }
            scheduleScrollToTrack(targetID, using: proxy, animated: true)
          }
          .onChange(of: viewed.id) { _, _ in
            previewTrackIDs = nil
            activeDragTrackID = nil
            isManualScrolling = false
            isReturnButtonVisible = false
            scrollButtonShowTask?.cancel()
            scrollButtonHideTask?.cancel()
            if autoScrollToPlayingTrack, let targetID = activeTrackID {
              scheduleScrollToTrack(targetID, using: proxy, animated: false)
            }
          }
          .onChange(of: autoScrollToPlayingTrack) { _, enabled in
            if enabled, !isManualScrolling, activeDragTrackID == nil, let targetID = activeTrackID {
              scheduleScrollToTrack(targetID, using: proxy, animated: false)
            }
          }
        }
      }
    } else {
      VStack(spacing: 10) {
        Image(systemName: "music.note.list")
          .font(.system(size: 32, weight: .light))
          .foregroundStyle(.secondary)
        Text(L10n.tr("No queue available, Tap a song in your library to start one."))
          .font(.subheadline)
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.center)
          .padding(.horizontal, 28)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(Color.clear)
    }
  }

  private func locateCurrentTrack(in activeTrackID: String, using proxy: ScrollViewProxy) {
    scrollButtonShowTask?.cancel()
    scrollButtonHideTask?.cancel()
    isReturnButtonVisible = false
    isManualScrolling = false
    withAnimation(TimbreMotion.panelToggle(reduceMotion: reduceMotion)) {
      proxy.scrollTo(activeTrackID, anchor: UnitPoint(x: 0.5, y: 0.35))
    }
  }

  private func beginManualScrollGrace(activeTrackID: String?, proxy: ScrollViewProxy) {
    guard activeTrackID != nil else { return }
    isManualScrolling = true
    if isReturnButtonVisible {
      scheduleReturnButtonAutoHide()
      return
    }
    scrollButtonShowTask?.cancel()
    scrollButtonShowTask = Task { @MainActor in
      try? await Task.sleep(for: .seconds(1.5))
      guard !Task.isCancelled, isManualScrolling else { return }
      isReturnButtonVisible = true
      scheduleReturnButtonAutoHide()
    }
  }

  private func scheduleReturnButtonAutoHide() {
    scrollButtonHideTask?.cancel()
    scrollButtonHideTask = Task { @MainActor in
      try? await Task.sleep(for: .seconds(3.5))
      guard !Task.isCancelled else { return }
      isReturnButtonVisible = false
    }
  }

  private func handleHoverMove(to targetIndex: Int, baseIDs: [String]) {
    guard let dragID = activeDragTrackID else { return }
    var working = previewTrackIDs ?? baseIDs
    guard let currentIdx = working.firstIndex(of: dragID),
      working.indices.contains(targetIndex),
      currentIdx != targetIndex
    else {
      return
    }
    let insertIdx = currentIdx < targetIndex ? targetIndex + 1 : targetIndex
    withAnimation(.snappy(duration: 0.22)) {
      working.move(fromOffsets: IndexSet(integer: currentIdx), toOffset: insertIdx)
      previewTrackIDs = working
    }
  }

  private func commitMove(from: Int, to: Int, inQueue queueID: UUID, baseIDs: [String]) {
    defer {
      previewTrackIDs = nil
      activeDragTrackID = nil
    }
    let finalIDs =
      previewTrackIDs
      ?? {
        var copy = baseIDs
        guard copy.indices.contains(from) else { return copy }
        copy.move(fromOffsets: IndexSet(integer: from), toOffset: to)
        return copy
      }()
    guard finalIDs != baseIDs else { return }

    var working = baseIDs
    for id in finalIDs {
      guard let src = working.firstIndex(of: id),
        let dst = finalIDs.firstIndex(of: id),
        src != dst
      else { continue }
      let adjustedDst = src < dst ? dst + 1 : dst
      working.move(fromOffsets: IndexSet(integer: src), toOffset: adjustedDst)
      player.moveInQueue(from: IndexSet(integer: src), to: adjustedDst, inQueue: queueID)
    }
    reorderFeedbackTrigger += 1
  }

  private func scheduleScrollToTrack(
    _ trackID: String, using proxy: ScrollViewProxy, animated: Bool
  ) {
    DispatchQueue.main.async {
      scrollToTrack(trackID, using: proxy, animated: animated)
    }
  }

  private func scrollToTrack(_ trackID: String, using proxy: ScrollViewProxy, animated: Bool) {
    let anchor = UnitPoint(x: 0.5, y: 0.35)
    if animated {
      withAnimation(.easeInOut(duration: 0.22)) {
        proxy.scrollTo(trackID, anchor: anchor)
      }
    } else {
      proxy.scrollTo(trackID, anchor: anchor)
    }
  }

  private func removeQueueTrack(at index: Int, inQueue queueID: UUID) {
    guard let entry = player.removeFromQueueWithUndo(at: index, inQueue: queueID) else { return }
    toastManager.show(
      L10n.tr("Removed from queue"),
      systemImage: "minus.circle",
      undoTitle: L10n.tr("Undo")
    ) {
      player.restoreToQueue(entry)
    }
  }

  private func clearQueueWithUndo(_ target: PlayQueue) {
    let snapshot = target
    let wasPlaying = snapshot.id == queues.activeID && player.isPlaying
    player.clearQueue(target.id)
    toastManager.show(
      L10n.tr("Cleared queue"),
      systemImage: "eraser",
      undoTitle: L10n.tr("Undo")
    ) {
      player.restoreQueue(snapshot, autoplay: wasPlaying)
    }
  }

  private func deleteQueue(_ queue: PlayQueue) {
    guard let entry = player.deleteQueueWithUndo(queue.id) else { return }
    deleteFeedbackTrigger += 1
    toastManager.show(
      L10n.tr("Deleted “%@”", L10n.displayQueueName(entry.queue.name)),
      systemImage: "trash",
      undoTitle: L10n.tr("Undo")
    ) {
      player.restoreDeletedQueue(entry)
    }
  }
}

extension View {
  @ViewBuilder
  fileprivate func applyQueueReturnCircleGlass(accentColor: Color) -> some View {
    if #available(macOS 26.0, *) {
      self
        .glassEffect(.regular.interactive(), in: .circle)
        .overlay {
          Circle()
            .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
            .allowsHitTesting(false)
        }
    } else {
      self
        .background(.regularMaterial, in: Circle())
        .overlay {
          Circle()
            .strokeBorder(accentColor.opacity(0.35), lineWidth: 0.75)
            .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.16), radius: 8, y: 3)
    }
  }
}

private struct OptionalQueueTrackContextMenu: ViewModifier {
  let options: QueueRowContextMenuOptions
  let trackID: String
  let onRemove: () -> Void

  func body(content: Content) -> some View {
    let hasTrackItems = options.hasAnyTrackMenuItem
    let hasRemove = options.showsRemoveFromQueue
    if hasTrackItems || hasRemove {
      content.contextMenu {
        if hasTrackItems {
          TrackMenuItems(ids: [trackID], favouriteID: trackID, options: options)
        }
        if hasRemove {
          if hasTrackItems {
            Divider()
          }
          Button(
            L10n.tr("Remove from Queue"), systemImage: "minus.circle", role: .destructive,
            action: onRemove)
        }
      }
    } else {
      content
    }
  }
}

private struct QueueTrackRowContainer: View {
  @Environment(\.appNavigation) private var navigation

  let index: Int
  let trackID: String
  let queueID: UUID
  let scopeID: String
  let track: Track?
  let isActive: Bool
  let isPlayingTrack: Bool
  let isAvailable: Bool
  var isFullPlayerInspector: Bool = false
  var isMiniPlayerInspector: Bool = false
  let useNeutralTint: Bool
  let neutralActiveColor: Color?
  let chipAccentColor: Color?
  let showsBottomDivider: Bool
  var allowsSubtitleNavigation: Bool = true
  var contextMenuOptions: QueueRowContextMenuOptions = .all
  let rowInsets: EdgeInsets
  let onTap: () -> Void
  var onArtworkTap: (() -> Void)? = nil
  let onDragStart: (String) -> Void
  let onHoverMove: (Int) -> Void
  let onMove: (Int, Int) -> Void
  let onRemove: () -> Void
  let onPlayNext: () -> Void

  @State private var isHovered = false
  @State private var isDropTargeted = false

  private var highlightColor: Color {
    if isDropTargeted {
      return Color.red.opacity(0.24)
    }
    if isHovered {
      return Color.primary.opacity(0.03)
    }
    if track == nil && isActive {
      return chipAccentColor?.opacity(0.12) ?? Color.white.opacity(0.08)
    }
    return .clear
  }

  var body: some View {
    rowContent
      .frame(maxWidth: .infinity, alignment: .leading)
      .background {
        if highlightColor != .clear {
          if isFullPlayerInspector || isMiniPlayerInspector {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
              .fill(highlightColor)
          } else {
            highlightColor
          }
        }
      }
      .overlay(alignment: .bottom) {
        if showsBottomDivider && !isFullPlayerInspector && !isMiniPlayerInspector {
          AppDivider(preset: .row(leadingIndent: 72))
            .allowsHitTesting(false)
        }
      }

      .onHover { hovering in
        withAnimation(.easeOut(duration: 0.12)) {
          isHovered = hovering
        }
      }
      .onDisappear {
        isHovered = false
        isDropTargeted = false
      }
      .modifier(
        OptionalQueueTrackContextMenu(
          options: contextMenuOptions,
          trackID: trackID,
          onRemove: onRemove
        )
      )
  }

  @ViewBuilder
  private var rowContent: some View {
    if let track {
      let artistTap: (() -> Void)? =
        allowsSubtitleNavigation
        ? { navigation.navigateToArtist(track.artist) }
        : nil

      ReorderableTrackRow(
        track: track,
        index: index,
        scopeID: scopeID,
        isActive: isActive,
        isPlayingTrack: isPlayingTrack,
        isAvailable: isAvailable,
        useNeutralTint: useNeutralTint,
        neutralActiveColor: neutralActiveColor,
        onTap: onTap,
        onArtworkTap: onArtworkTap ?? onTap,
        onArtistTap: artistTap,
        onMove: onMove,
        onHoverMove: onHoverMove,
        onDragStart: onDragStart,
        onRemove: nil,
        removeHelp: L10n.tr("Remove from Queue"),
        isFullPlayerInspector: isFullPlayerInspector,
        isMiniPlayerInspector: isMiniPlayerInspector,
        isRowHovered: isHovered,
        onDropTargetChanged: { targeted in
          withAnimation(.easeOut(duration: 0.12)) {
            isDropTargeted = targeted
          }
        }
      )
      .padding(rowInsets)
    } else {
      Button(action: onTap) {
        Text(L10n.tr("Missing song"))
          .foregroundStyle(.secondary)
          .padding(rowInsets)
          .frame(maxWidth: .infinity, alignment: .leading)
          .contentShape(Rectangle())
      }
      .buttonStyle(.borderless)
    }
  }
}

private struct QueueChipView: View {
  let queue: PlayQueue
  let isViewed: Bool
  let isPlayingQueue: Bool
  let isAudioPlaying: Bool
  let usesTransparentSurface: Bool
  let canDelete: Bool
  let accentColor: Color?
  let onSelect: () -> Void
  let onRename: () -> Void
  let onClear: () -> Void
  let onDelete: () -> Void

  private var fillColor: Color {
    if let accentColor {
      return isViewed ? accentColor.opacity(0.16) : Color.primary.opacity(0.06)
    }
    return isViewed ? Color.white.opacity(0.18) : Color.white.opacity(0.07)
  }

  private var selectedForeground: Color {
    accentColor ?? Color.primary
  }

  private var iconForeground: Color {
    isViewed ? selectedForeground : .secondary
  }

  private var labelForeground: Color {
    isViewed ? selectedForeground : .secondary
  }

  private var displayName: String {
    L10n.displayQueueName(queue.name)
  }

  var body: some View {
    Button(action: onSelect) {
      HStack(spacing: 5) {
        if isPlayingQueue {
          Image(systemName: isAudioPlaying ? "speaker.wave.2.fill" : "speaker.fill")
            .font(.caption2.weight(.bold))
            .foregroundStyle(iconForeground)
        }
        Text(displayName)
          .font(.footnote.weight(isViewed || isPlayingQueue ? .semibold : .medium))
          .foregroundStyle(labelForeground)
          .lineLimit(1)
          .truncationMode(.tail)
          .frame(maxWidth: 140)
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 6)
      .background(fillColor, in: Capsule())
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .help(displayName)
    .accessibilityIdentifier("queues.chip.\(queue.id.uuidString)")
    .accessibilityAddTraits(isViewed ? [.isSelected] : [])
    .contextMenu {
      if !isViewed {
        Button(L10n.tr("View Queue"), systemImage: "eye", action: onSelect)
      }
      Button(L10n.tr("Rename…"), systemImage: "pencil", action: onRename)
      if !queue.trackIDs.isEmpty {
        Button(L10n.tr("Clear Queue"), systemImage: "eraser", role: .destructive, action: onClear)
      }
      if canDelete {
        Divider()
        Button(L10n.tr("Delete Queue"), systemImage: "trash", role: .destructive, action: onDelete)
      }
    }
  }
}

private struct QueueSwitcherSheet: View {
  let player: PlayerController
  let library: LibraryStore
  let queues: QueueStore

  @Environment(\.languageManager) private var languageManager
  @Environment(\.themeManager) private var themeManager
  @Environment(\.toastManager) private var toastManager
  @Environment(\.dismiss) private var dismiss

  @State private var renamingQueue: PlayQueue?
  @State private var clearingQueue: PlayQueue?

  var body: some View {
    let canDeleteQueues = !queues.queues.isEmpty
    let viewedID = queues.viewed?.id
    let isAudioPlaying = player.isPlaying

    NavigationStack {
      List {
        Section {
          ForEach(Array(queues.queues.enumerated()), id: \.element.id) { index, queue in
            let isPlayingQueue = queue.id == queues.playingQueueID
            let isViewed = queue.id == viewedID
            QueueSwitcherRowView(
              queue: queue,
              player: player,
              library: library,
              isPlayingQueue: isPlayingQueue,
              isViewed: isViewed,
              isAudioPlaying: isAudioPlaying,
              canDelete: canDeleteQueues,
              onSelect: {
                queues.selectViewedQueue(queue.id)
                dismiss()
              },
              onRename: { renamingQueue = queue },
              onClear: { clearingQueue = queue },
              onDelete: { deleteQueue(queue) }
            )
            .overlay(alignment: .bottom) {
              if index < queues.queues.count - 1 {
                AppDivider(preset: .row(leadingIndent: 28))
                  .allowsHitTesting(false)
              }
            }
            .listRowSeparator(.hidden)
            .swipeActions(edge: .trailing, allowsFullSwipe: canDeleteQueues) {
              if canDeleteQueues {
                Button(role: .destructive) {
                  deleteQueue(queue)
                } label: {
                  Label(L10n.tr("Delete"), systemImage: "trash.fill")
                }
                .tint(.red)
              }
              Button {
                renamingQueue = queue
              } label: {
                Label(L10n.tr("Rename"), systemImage: "pencil")
              }
              .tint(.indigo)
            }
            .deleteDisabled(!canDeleteQueues)
          }
        } header: {
          Text(L10n.queueCount(queues.queues.count))
            .textCase(nil)
        } footer: {
          Text(
            canDeleteQueues
              ? L10n.tr("Use the buttons on a queue or right-click to manage it")
              : L10n.tr("No queue available"))
        }
      }
      .listStyle(.inset)
      .hiddenScrollBackgroundIfThemed(themeManager)
      .background { ThemeBackdropView() }
      .navigationTitle(L10n.tr("Switch Queue"))
      .modifier(QueueInlineNavTitleModifier())
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button(L10n.tr("Done")) { dismiss() }
            .accessibilityIdentifier("queues.switcher.doneButton")
        }
      }
    }
    .frame(minWidth: 420, minHeight: 380)
    .confirmationDialog(
      L10n.tr(
        "Remove every song from “%@”?", clearingQueue.map { L10n.displayQueueName($0.name) } ?? ""),
      isPresented: Binding(get: { clearingQueue != nil }, set: { if !$0 { clearingQueue = nil } }),
      titleVisibility: .visible,
      presenting: clearingQueue
    ) { target in
      Button(L10n.tr("Clear Queue"), role: .destructive) {
        clearQueueWithUndo(target)
      }
      Button(L10n.tr("Cancel"), role: .cancel) {}
    }
    .sheet(item: $renamingQueue) { queue in
      NamePromptSheet(
        title: L10n.tr("Rename Queue"),
        subtitle: L10n.tr("Choose a new name for this queue."),
        placeholder: L10n.tr("Queue name"),
        confirmLabel: L10n.tr("Rename"),
        systemImage: "list.bullet",
        initialName: queue.name
      ) { trimmed in
        queues.rename(queue.id, to: trimmed)
      }
      .environment(\.languageManager, languageManager)
      .environment(\.locale, languageManager.effectiveLocale)
      .applyTheme(themeManager)
    }
    .overlay(alignment: .bottom) {
      ToastOverlayView()
    }
  }

  private func deleteQueue(_ queue: PlayQueue) {
    guard let entry = player.deleteQueueWithUndo(queue.id) else { return }
    toastManager.show(
      L10n.tr("Deleted “%@”", L10n.displayQueueName(entry.queue.name)),
      systemImage: "trash",
      undoTitle: L10n.tr("Undo")
    ) {
      player.restoreDeletedQueue(entry)
    }
  }

  private func clearQueueWithUndo(_ target: PlayQueue) {
    let snapshot = target
    let wasPlaying = snapshot.id == queues.activeID && player.isPlaying
    player.clearQueue(target.id)
    toastManager.show(
      L10n.tr("Cleared queue"),
      systemImage: "eraser",
      undoTitle: L10n.tr("Undo")
    ) {
      player.restoreQueue(snapshot, autoplay: wasPlaying)
    }
  }
}

private struct QueueSwitcherRowView: View {
  let queue: PlayQueue
  let player: PlayerController
  let library: LibraryStore
  let isPlayingQueue: Bool
  let isViewed: Bool
  let isAudioPlaying: Bool
  let canDelete: Bool
  let onSelect: () -> Void
  let onRename: () -> Void
  let onClear: () -> Void
  let onDelete: () -> Void

  @Environment(\.themeManager) private var themeManager

  var body: some View {
    HStack(spacing: 10) {
      Button(action: onSelect) {
        HStack(spacing: 10) {
          Group {
            if isPlayingQueue {
              Image(systemName: isAudioPlaying ? "speaker.wave.2.fill" : "speaker.fill")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(themeManager.accentColor)
            } else if isViewed {
              Image(systemName: "checkmark")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(themeManager.accentColor)
            } else {
              Image(systemName: "list.bullet")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
          }
          .frame(width: 18)

          VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
              Text(L10n.displayQueueName(queue.name))
                .fontWeight(isViewed || isPlayingQueue ? .semibold : .regular)
                .foregroundStyle(isViewed ? themeManager.accentColor : .primary)
                .lineLimit(2)
              if isPlayingQueue {
                Text(L10n.tr("Playing"))
                  .font(.caption2.weight(.semibold))
                  .foregroundStyle(themeManager.accentColor)
                  .lineLimit(1)
                  .fixedSize(horizontal: true, vertical: false)
                  .padding(.horizontal, 6)
                  .padding(.vertical, 2)
                  .background(themeManager.accentColor.opacity(0.14), in: Capsule())
                  .layoutPriority(1)
              }
            }
            QueueSummary(
              queue: queue, isPlayingQueue: isPlayingQueue, player: player, library: library)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .contentShape(Rectangle())
        }
      }
      .buttonStyle(.borderless)

      HStack(spacing: 2) {
        Button(action: onRename) {
          Image(systemName: "pencil")
            .font(.subheadline)
            .foregroundStyle(Color.secondary)
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(L10n.tr("Rename…"))
        .accessibilityLabel(L10n.tr("Rename…"))

        if !queue.trackIDs.isEmpty {
          Button(action: onClear) {
            Image(systemName: "eraser")
              .font(.subheadline)
              .foregroundStyle(Color.secondary)
              .frame(width: 28, height: 28)
              .contentShape(Rectangle())
          }
          .buttonStyle(.borderless)
          .help(L10n.tr("Clear Queue"))
          .accessibilityLabel(L10n.tr("Clear Queue"))
        }

        Button(action: onDelete) {
          Image(systemName: "trash")
            .font(.subheadline)
            .foregroundStyle(canDelete ? Color.secondary : Color.secondary.opacity(0.35))
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(!canDelete)
        .help(canDelete ? L10n.tr("Delete Queue") : L10n.tr("No queue available"))
        .accessibilityLabel(L10n.tr("Delete Queue"))
      }
    }
    .accessibilityIdentifier("queues.switcher.row.\(queue.id.uuidString)")
    .background(isViewed ? themeManager.accentColor.opacity(0.10) : .clear)
    .contextMenu { queueMenuItems }
  }

  @ViewBuilder
  private var queueMenuItems: some View {
    if !isViewed {
      Button(L10n.tr("View Queue"), systemImage: "eye", action: onSelect)
    }
    Button(L10n.tr("Rename…"), systemImage: "pencil", action: onRename)
    if !queue.trackIDs.isEmpty {
      Button(L10n.tr("Clear Queue"), systemImage: "eraser", role: .destructive, action: onClear)
    }
    if canDelete {
      Divider()
      Button(L10n.tr("Delete Queue"), systemImage: "trash", role: .destructive, action: onDelete)
    }
  }
}

private struct QueueSummary: View {
  let queue: PlayQueue
  let isPlayingQueue: Bool
  let player: PlayerController
  let library: LibraryStore

  var body: some View {
    Text(text).font(.footnote.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
  }

  private var text: String {
    guard let id = queue.currentTrackID, let track = library.track(id) else {
      return queue.trackIDs.isEmpty ? L10n.tr("Empty") : L10n.songCount(queue.trackIDs.count)
    }
    return L10n.tr(
      "%@ · %@ at %@", L10n.songCount(queue.trackIDs.count), track.title,
      formatTime(isPlayingQueue ? player.currentTime : queue.position))
  }
}

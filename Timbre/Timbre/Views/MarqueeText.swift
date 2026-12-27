import SwiftUI

@Observable
final class MarqueeBarrierCoordinator {
  static let shared = MarqueeBarrierCoordinator()

  struct GroupState {
    var cycleID: Int = 0
    var finishedMembers: Set<Int> = []
    var totalMembers: Int = 0
    var releasePending: Bool = false
  }

  private var groups: [AnyHashable: GroupState] = [:]

  func register(groupID: AnyHashable, memberID: Int) -> GroupState {
    var state = groups[groupID] ?? GroupState()
    if memberID + 1 > state.totalMembers {
      state.totalMembers = memberID + 1
    }
    groups[groupID] = state
    return state
  }

  func state(for groupID: AnyHashable) -> GroupState {
    groups[groupID] ?? GroupState()
  }

  func reset(groupID: AnyHashable) {
    var state = groups[groupID] ?? GroupState()
    state.cycleID += 1
    state.finishedMembers = []
    state.releasePending = false
    groups[groupID] = state
  }

  func markMemberFinished(groupID: AnyHashable, memberID: Int, activeMembers: Set<Int>) {
    var state = groups[groupID] ?? GroupState()
    state.finishedMembers.insert(memberID)
    let required = activeMembers.isEmpty ? Set(0..<max(state.totalMembers, 1)) : activeMembers
    if required.isSubset(of: state.finishedMembers) {
      state.releasePending = true
    }
    groups[groupID] = state
  }

  func releaseNextCycle(groupID: AnyHashable) {
    var state = groups[groupID] ?? GroupState()
    guard state.releasePending else { return }
    state.cycleID += 1
    state.finishedMembers = []
    state.releasePending = false
    groups[groupID] = state
  }
}

struct MarqueeText: View {
  let text: String
  var font: Font = .body
  var alignment: Alignment = .leading
  var speed: CGFloat = 32
  var pauseDuration: TimeInterval = 1.6
  var spacing: CGFloat = 36
  var fadeWidth: CGFloat = 14
  var isPaused: Bool = false
  var resetKey: AnyHashable? = nil
  var syncGroup: AnyHashable? = nil
  var syncOrder: Int = 0

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var containerWidth: CGFloat = 0
  @State private var textWidth: CGFloat = 0
  @State private var offset: CGFloat = 0
  @State private var isScrolling = false
  @State private var lastResetKey: AnyHashable?
  @State private var coordinator = MarqueeBarrierCoordinator.shared
  @State private var pausedOffset: CGFloat = 0
  @State private var resumeGeneration: Int = 0

  private var overflow: CGFloat {
    max(textWidth - containerWidth, 0)
  }

  private var shouldScroll: Bool {
    !reduceMotion && containerWidth > 1 && overflow > 2
  }

  private var loopDistance: CGFloat {
    textWidth + spacing
  }

  private var groupState: MarqueeBarrierCoordinator.GroupState {
    guard let syncGroup else { return MarqueeBarrierCoordinator.GroupState() }
    return coordinator.state(for: syncGroup)
  }

  private var runToken: RunToken {
    RunToken(
      text: text,
      reduceMotion: reduceMotion,
      resetKey: resetKey,
      cycleID: groupState.cycleID,
      releasePending: groupState.releasePending,
      resumeGeneration: resumeGeneration
    )
  }

  var body: some View {
    Text(text.isEmpty ? " " : text)
      .font(font)
      .lineLimit(1)
      .opacity(0)
      .frame(minWidth: 0, maxWidth: textWidth > 0 ? textWidth : nil, alignment: alignment)
      .allowsHitTesting(false)
      .background {
        GeometryReader { geo in
          Color.clear
            .onAppear { containerWidth = geo.size.width }
            .onChange(of: geo.size.width) { _, w in containerWidth = w }
        }
        .allowsHitTesting(false)
      }
      .background {
        Text(text)
          .font(font)
          .lineLimit(1)
          .fixedSize(horizontal: true, vertical: false)
          .hidden()
          .background {
            GeometryReader { geo in
              Color.clear
                .onAppear { textWidth = geo.size.width }
                .onChange(of: geo.size.width) { _, w in textWidth = w }
            }
          }
        .allowsHitTesting(false)
      }
      .overlay(alignment: .leading) {
        if shouldScroll {
          HStack(spacing: spacing) {
            Text(text)
              .font(font)
              .lineLimit(1)
              .fixedSize(horizontal: true, vertical: false)

            Text(text)
              .font(font)
              .lineLimit(1)
              .fixedSize(horizontal: true, vertical: false)
          }
          .offset(x: offset)
          .mask { edgeMask }
          .allowsHitTesting(false)
        } else {
          Text(text)
            .font(font)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: alignment)
            .allowsHitTesting(false)
        }
      }
      .clipped()
      .contentShape(Rectangle())
      .onAppear {
        lastResetKey = resetKey
        if let syncGroup {
          _ = coordinator.register(groupID: syncGroup, memberID: syncOrder)
        }
      }
      .onChange(of: isPaused) { wasPaused, nowPaused in
        if wasPaused && !nowPaused && shouldScroll {
          resumeGeneration += 1
        }
      }
      .onChange(of: resetKey) { _, newKey in
        if newKey != lastResetKey {
          lastResetKey = newKey
          pausedOffset = 0
          resetOffsetImmediately()
          if let syncGroup {
            coordinator.reset(groupID: syncGroup)
          }
        }
      }
      .task(id: runToken) {
        if let syncGroup {
          _ = coordinator.register(groupID: syncGroup, memberID: syncOrder)
        }

        guard let syncGroup else {
          resetOffsetImmediately()
          guard shouldScroll else { return }
          while !Task.isCancelled {
            let donePause = await waitWhileRunning(seconds: pauseDuration)
            guard donePause, !Task.isCancelled else { return }
            let completed = await scrollOneFullLap()
            guard completed, !Task.isCancelled else { return }
          }
          return
        }

        let state = coordinator.state(for: syncGroup)

        if state.releasePending {
          isScrolling = false
          if syncOrder == 0 {
            let donePause = await waitWhileRunning(seconds: pauseDuration)
            guard donePause, !Task.isCancelled else { return }
            coordinator.releaseNextCycle(groupID: syncGroup)
          }
          return
        }

        if pausedOffset == 0 {
          resetOffsetImmediately()
        }
        let doneStartPause = await waitWhileRunning(seconds: pauseDuration)
        guard doneStartPause, !Task.isCancelled else { return }

        var measureWait = 0
        while (containerWidth <= 1 || textWidth <= 1) && measureWait < 10 && !Task.isCancelled {
          try? await Task.sleep(for: .milliseconds(40))
          measureWait += 1
        }
        guard !Task.isCancelled else { return }

        if !shouldScroll {
          coordinator.markMemberFinished(
            groupID: syncGroup,
            memberID: syncOrder,
            activeMembers: [0, 1]
          )
          return
        }

        let completedOneLap = await scrollOneFullLap()
        guard completedOneLap, !Task.isCancelled else { return }

        coordinator.markMemberFinished(
          groupID: syncGroup,
          memberID: syncOrder,
          activeMembers: [0, 1]
        )
      }
  }

  private func scrollOneFullLap() async -> Bool {
    let distance = loopDistance
    var remaining = distance + offset
    if remaining <= 0.5 {
      resetOffsetImmediately()
      remaining = distance
    }

    while remaining > 0.5 && !Task.isCancelled {
      while isPaused && !Task.isCancelled {
        isScrolling = false
        let frozen = offset
            pausedOffset = frozen
            var freezeTx = Transaction()
            freezeTx.disablesAnimations = true
            withTransaction(freezeTx) {
              offset = frozen
            }
        try? await Task.sleep(for: .milliseconds(100))
      }
      guard !Task.isCancelled else { return false }

      let segDuration = max(Double(remaining / max(speed, 1)), 0.15)
      let segStart = Date.timeIntervalSinceReferenceDate
      let startOffset = offset
      let targetOffset = -distance

      isScrolling = true
            var snapTx = Transaction()
            snapTx.disablesAnimations = true
            withTransaction(snapTx) {
              offset = startOffset
            }
            await Task.yield()
            withAnimation(.linear(duration: segDuration)) {
              offset = targetOffset
            }

      let finished = await waitSegmentOrPause(start: segStart, duration: segDuration)
      guard !Task.isCancelled else { return false }

      if finished {
        pausedOffset = 0
        resetOffsetImmediately()
        isScrolling = false
        return true
      } else {
        let elapsed = max(0, Date.timeIntervalSinceReferenceDate - segStart)
        let ratio = min(1, elapsed / max(segDuration, 0.001))
        let current = startOffset + (targetOffset - startOffset) * CGFloat(ratio)
        pausedOffset = current
        var pauseTx = Transaction()
        pauseTx.disablesAnimations = true
        withTransaction(pauseTx) {
          offset = current
        }
        isScrolling = false
        remaining = max(0, distance + current)
      }
    }
    return true
  }

  private func resetOffsetImmediately() {
    var tx = Transaction()
    tx.disablesAnimations = true
    withTransaction(tx) {
      offset = 0
    }
  }

  private func waitWhileRunning(seconds: TimeInterval) async -> Bool {
    guard seconds > 0 else { return true }
    let deadline = Date.timeIntervalSinceReferenceDate + seconds
    while !Task.isCancelled {
      if !isPaused {
        let rem = deadline - Date.timeIntervalSinceReferenceDate
        if rem <= 0 { return true }
        try? await Task.sleep(for: .milliseconds(min(60, Int(rem * 1000))))
      } else {
        try? await Task.sleep(for: .milliseconds(100))
      }
    }
    return false
  }

  private func waitSegmentOrPause(start: TimeInterval, duration: TimeInterval) async -> Bool {
    let deadline = start + duration
    while !Task.isCancelled {
      if isPaused { return false }
      if Date.timeIntervalSinceReferenceDate >= deadline { return true }
      try? await Task.sleep(for: .milliseconds(40))
    }
    return false
  }

  @ViewBuilder
  private var edgeMask: some View {
    let width = max(containerWidth, 1)
    let ratio = min(fadeWidth / width, 0.16)
    let showLeft = offset < -1
    let showRight = true

    LinearGradient(
      stops: [
        .init(color: showLeft ? .clear : .black, location: 0),
        .init(color: .black, location: showLeft ? ratio : 0),
        .init(color: .black, location: showRight ? 1 - ratio : 1),
        .init(color: showRight ? .clear : .black, location: 1),
      ],
      startPoint: .leading,
      endPoint: .trailing
    )
  }

  private struct RunToken: Equatable {
    let text: String
    let reduceMotion: Bool
    let resetKey: AnyHashable?
    let cycleID: Int
    let releasePending: Bool
    let resumeGeneration: Int
  }
}

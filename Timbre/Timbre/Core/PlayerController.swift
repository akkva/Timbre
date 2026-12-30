import AVFoundation
import AppKit
import MediaPlayer
import Observation

struct RemovedQueueEntry: Sendable, Equatable {
  let queueID: UUID
  let trackID: String
  let index: Int
  let wasCurrent: Bool
  let position: TimeInterval
  let wasPlaying: Bool

  init(
    queueID: UUID,
    trackID: String,
    index: Int,
    wasCurrent: Bool,
    position: TimeInterval,
    wasPlaying: Bool
  ) {
    self.queueID = queueID
    self.trackID = trackID
    self.index = index
    self.wasCurrent = wasCurrent
    self.position = position
    self.wasPlaying = wasPlaying
  }
}

struct DeletedQueueEntry: Sendable, Equatable {
  let record: DeletedQueueRecord
  let wasPlaying: Bool

  var queue: PlayQueue { record.queue }
  var index: Int { record.index }
  var wasActive: Bool { record.wasActive }
  var wasViewed: Bool { record.wasViewed }

  init(
    record: DeletedQueueRecord,
    wasPlaying: Bool
  ) {
    self.record = record
    self.wasPlaying = wasPlaying
  }
}

@MainActor @Observable
final class PlayerController {
  private struct PlayerSettingsFile: Codable {
    var enabled: Bool = false
    var preamp: Float = 0
    var gains: [Float] = Array(repeating: 0, count: EQSettings.frequencies.count)
    var presetName: String? = "Flat"
    var volume: Float? = nil
    var isMuted: Bool? = nil
    var crossfadeEnabled: Bool? = nil
    var crossfadeDuration: TimeInterval? = nil
  }

  enum SleepMode: Equatable {
    case off
    case until(Date)
    case endOfTrack
  }

  private(set) var currentTrack: Track?
  private(set) var isPlaying = false
  private(set) var duration: TimeInterval = 0
  private(set) var currentTime: TimeInterval = 0
  var errorMessage: String?
  private(set) var sleepMode: SleepMode = .off
  var eq: EQSettings {
    didSet {
      engine.apply(eq)
      persistSettings()
    }
  }
  var volume: Float {
    didSet {
      let clamped = Self.clampVolume(volume)
      if volume != clamped {
        volume = clamped
        return
      }
      if clamped > 0, isMuted {
        isMuted = false
        return
      }
      applyEffectiveVolume()
      persistSettings()
    }
  }
  var isMuted: Bool {
    didSet {
      applyEffectiveVolume()
      persistSettings()
    }
  }
  var crossfadeEnabled: Bool {
    didSet {
      syncCrossfadeConfig()
      persistSettings()
    }
  }
  var crossfadeDuration: TimeInterval {
    didSet {
      let clamped = Self.clampCrossfadeDuration(crossfadeDuration)
      if crossfadeDuration != clamped {
        crossfadeDuration = clamped
        return
      }
      syncCrossfadeConfig()
      persistSettings()
    }
  }
  @ObservationIgnored private var preMuteVolume: Float = 1.0
  @ObservationIgnored private var isCrossfadingTransition = false

  @ObservationIgnored let library: LibraryStore
  @ObservationIgnored let queues: QueueStore
  @ObservationIgnored private let history: PlayHistoryStore
  @ObservationIgnored private var listened: TimeInterval = 0
  @ObservationIgnored private var playCounted = false
  @ObservationIgnored private var markedRecent = false
  @ObservationIgnored private let engine: AudioEngine
  @ObservationIgnored private let settingsURL: URL
  @ObservationIgnored private var isLoaded = false
  @ObservationIgnored private var ticker: Timer?
  @ObservationIgnored private var tickCount = 0
  @ObservationIgnored private var sleepTask: Task<Void, Never>?
  @ObservationIgnored private var observers: [NSObjectProtocol] = []
  @ObservationIgnored private var commandTargets: [(MPRemoteCommand, Any)] = []
  @ObservationIgnored var nowProvider: () -> Date = Date.init
  @ObservationIgnored private var isRecoveringResume = false
  @ObservationIgnored var onTrackChangedNotification: ((Track, Bool) -> Void)?

  static let maxConsecutiveFailures = 3
  static let restartThreshold: TimeInterval = 3
  static let tickInterval: TimeInterval = 0.25
  static let recentAfter: TimeInterval = 5
  static let crossfadeRange: ClosedRange<TimeInterval> = 1...12

  init(
    library: LibraryStore, queues: QueueStore, history: PlayHistoryStore, engine: AudioEngine,
    settingsURL: URL
  ) {
    self.library = library
    self.queues = queues
    self.history = history
    self.engine = engine
    self.settingsURL = settingsURL
    let loadedSettings = Persistence.load(PlayerSettingsFile.self, from: settingsURL)
    if let loadedSettings {
      eq = EQSettings(
        enabled: loadedSettings.enabled,
        preamp: loadedSettings.preamp,
        gains: loadedSettings.gains,
        presetName: loadedSettings.presetName
      )
      let loadedVolume = Self.clampVolume(loadedSettings.volume ?? 1.0)
      volume = loadedVolume
      preMuteVolume = loadedVolume > 0 ? loadedVolume : 1.0
      isMuted = loadedSettings.isMuted ?? false
      crossfadeEnabled = loadedSettings.crossfadeEnabled ?? false
      crossfadeDuration = Self.clampCrossfadeDuration(loadedSettings.crossfadeDuration ?? 4)
    } else {
      eq = EQSettings()
      volume = 1.0
      preMuteVolume = 1.0
      isMuted = false
      crossfadeEnabled = false
      crossfadeDuration = 4
    }
    engine.apply(eq)
    applyEffectiveVolume()
    syncCrossfadeConfig()
    engine.onTrackEnded = { [weak self] in self?.trackDidEnd() }
    engine.onIsPlayingChanged = { [weak self] playing in
      guard let self else { return }
      if playing {
        if !self.isPlaying {
          self.isPlaying = true
          self.updateNowPlaying()
        }
      } else if self.isPlaying {
        let pos = self.bestCurrentPosition()
        self.isPlaying = false
        self.currentTime = pos
        self.queues.setActivePosition(pos)
        self.updateNowPlaying()
      }
    }
    library.onBeforeDeletingTracks = { [weak self] ids in self?.prepareForDeletingTracks(ids) }
    library.onTracksRemoved = { [weak self] ids in self?.tracksRemoved(ids) }
    library.onTracksRemapped = { [weak self] map in self?.tracksRemapped(map) }
    library.onTrackUpdated = { [weak self] track in self?.trackUpdated(track) }
    library.onFolderAdded = { [weak self] name, trackIDs in
      self?.syncFolderQueue(name: name, trackIDs: trackIDs)
    }
    observeSystem()
    registerRemoteCommands()
    let timer = Timer(timeInterval: Self.tickInterval, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.tick() }
    }
    RunLoop.main.add(timer, forMode: .common)
    ticker = timer
  }

  func shutdown() {
    isCrossfadingTransition = false
    ticker?.invalidate()
    ticker = nil
    sleepTask?.cancel()
    observers.forEach(NotificationCenter.default.removeObserver)
    observers = []
    commandTargets.forEach { $0.0.removeTarget($0.1) }
    commandTargets = []
    engine.onTrackEnded = nil
    engine.onIsPlayingChanged = nil
    onTrackChangedNotification = nil
    engine.unload()
    isPlaying = false
  }

  // MARK: Loading

  private func loadCurrent(autoplay: Bool, at position: TimeInterval) -> Bool {
    isCrossfadingTransition = false
    isLoaded = false
    let previousTrackID = currentTrack?.id
    guard let activeQueue = queues.active,
      let id = activeQueue.currentTrackID,
      let track = library.track(id)
    else { return false }
    currentTrack = track
    duration = track.duration
    currentTime = 0
    guard let url = library.url(for: track) else { return false }
    do {
      try engine.load(url: url)
    } catch {
      return false
    }
    isLoaded = true
    listened = 0
    playCounted = false
    markedRecent = false
    duration = engine.duration
    if position > 0, position < engine.duration - 1 { engine.seek(to: position) }
    currentTime = engine.currentTime
    if autoplay { startEngine() }
    isPlaying = engine.isPlaying
    updateNowPlaying()
    if previousTrackID != track.id {
      onTrackChangedNotification?(track, isPlaying)
    }
    return true
  }

  private func startEngine() {
    engine.play()
  }

  private func bestCurrentPosition() -> TimeInterval {
    let candidate: TimeInterval
    if isLoaded && engine.hasLoadedMedia {
      let engTime = engine.currentTime
      candidate = (engTime > 0 || currentTime == 0) ? engTime : currentTime
    } else if currentTime > 0 {
      candidate = currentTime
    } else {
      candidate = queues.active?.position ?? 0
    }
    guard candidate.isFinite else { return 0 }
    let clamped = max(0, candidate)
    return duration > 0 ? min(clamped, duration) : clamped
  }

  private func startCurrent(
    autoplay: Bool, at position: TimeInterval = 0, startingFailures: Int = 0
  ) {
    isCrossfadingTransition = false
    var failures = startingFailures
    var position = position
    while true {
      guard queues.active?.currentTrackID != nil else {
        clearPlayback()
        return
      }
      if loadCurrent(autoplay: autoplay, at: position) { return }
      position = 0
      failures += 1
      var advanced: String?
      if failures < Self.maxConsecutiveFailures {
        queues.updateActive { advanced = $0.next(auto: false) }
      }
      if advanced == nil {
        engine.unload()
        isPlaying = false
        errorMessage =
          failures > 1
          ? L10n.tr("Playback stopped: %@ songs in a row could not be played.", String(failures))
          : L10n.tr("“%@” could not be played.", currentTrack?.title ?? L10n.tr("This song"))
        updateNowPlaying()
        return
      }
    }
  }

  private func clearPlayback() {
    isCrossfadingTransition = false
    engine.unload()
    isLoaded = false
    currentTrack = nil
    isPlaying = false
    duration = 0
    currentTime = 0
    updateNowPlaying()
  }

  // MARK: Starting playback

  func play(_ ids: [String], startAt: Int) {
    guard !ids.isEmpty else { return }
    _ = queues.ensureActiveQueue()
    errorMessage = nil
    queues.updateActive { $0.replace(with: ids, startAt: startAt) }
    startCurrent(autoplay: true)
  }

  func playInNewQueue(_ ids: [String], startAt: Int = 0, name: String? = nil) {
    guard !ids.isEmpty else { return }
    persistPosition()
    _ = queues.addQueue(name: name, trackIDs: ids, startAt: startAt, activate: true)
    errorMessage = nil
    startCurrent(autoplay: true)
  }

  func playInNamedQueue(_ ids: [String], name: String, startAt: Int = 0, shuffle: Bool? = nil) {
    guard !ids.isEmpty else { return }
    persistPosition()
    let queueID = queues.createOrReplaceQueue(named: name, trackIDs: ids, startAt: startAt)
    queues.setActive(queueID)
    if let shuffle {
      var rng = SystemRandomNumberGenerator()
      queues.updateActive { $0.setShuffle(shuffle, using: &rng) }
    }
    errorMessage = nil
    startCurrent(autoplay: true)
  }

  func syncNamedQueue(_ ids: [String], name: String) {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !ids.isEmpty, !trimmed.isEmpty else { return }
    syncQueuePreservingPlayback(name: trimmed, trackIDs: ids)
  }

  func playNext(_ ids: [String]) {
    guard !ids.isEmpty else { return }
    _ = queues.ensureActiveQueue()
    let wasEmpty = queues.active?.currentTrackID == nil
    queues.updateActive { $0.insertNext(ids) }
    if wasEmpty { startCurrent(autoplay: true) }
  }

  func addToQueue(_ ids: [String], queue: UUID?) {
    guard !ids.isEmpty else { return }
    let target: UUID
    if let queue {
      target = queue
    } else if let viewedID = queues.viewedQueueID {
      target = viewedID
    } else {
      target = queues.ensureActiveQueue()
    }
    let startsPlayback = target == queues.activeID && queues.active?.currentTrackID == nil
    queues.update(target) { $0.append(ids) }
    if startsPlayback { startCurrent(autoplay: true) }
  }

  // MARK: Transport

  func togglePlayPause() {
    if isPlaying && !engine.isPlaying {
      isPlaying = false
    }
    if isPlaying {
      pause()
    } else {
      resume()
    }
  }

  func resume() {
    if isPlaying && !engine.isPlaying {
      isPlaying = false
    }
    guard !isPlaying else { return }
    errorMessage = nil
    let savedPosition = bestCurrentPosition()

    if isLoaded && engine.hasLoadedMedia {
      startEngine()
      isPlaying = engine.isPlaying
      if isPlaying {
        updateNowPlaying()
        return
      }
      if !isRecoveringResume {
        isRecoveringResume = true
        defer { isRecoveringResume = false }
        isLoaded = false
        queues.setActivePosition(savedPosition)
        startCurrent(autoplay: true, at: savedPosition)
        return
      }
      updateNowPlaying()
    } else {
      startCurrent(autoplay: true, at: savedPosition)
    }
  }

  func pause() {
    isCrossfadingTransition = false
    guard isPlaying else { return }
    engine.pause()
    isPlaying = false
    currentTime = engine.currentTime
    persistPosition()
    updateNowPlaying()
  }

  func next() {
    let wasPlaying = isPlaying
    if wasPlaying, crossfadeEnabled, !isCrossfadingTransition, sleepMode != .endOfTrack {
      if attemptCrossfadeTransition(auto: false, fadeDuration: min(crossfadeDuration, 3)) {
        return
      }
    }
    var advanced: String?
    queues.updateActive { advanced = $0.next(auto: false) }
    if advanced != nil { startCurrent(autoplay: wasPlaying) }
  }

  func previous() {
    if isLoaded, engine.currentTime > Self.restartThreshold {
      seek(to: 0)
      return
    }
    let wasPlaying = isPlaying
    queues.updateActive { _ = $0.previous() }
    startCurrent(autoplay: wasPlaying)
  }

  func seek(to time: TimeInterval) {
    isCrossfadingTransition = false
    guard isLoaded else { return }
    let clamped = min(max(time, 0), max(duration, 0))
    engine.seek(to: clamped)
    currentTime = engine.currentTime
    queues.setActivePosition(currentTime)
    updateNowPlaying()
  }

  func seek(by delta: TimeInterval) {
    let base = isLoaded ? engine.currentTime : currentTime
    seek(to: base + delta)
  }

  func jump(to index: Int) {
    errorMessage = nil
    queues.updateActive { $0.jump(to: index) }
    startCurrent(autoplay: true)
  }

  func toggleShuffle() {
    var rng = SystemRandomNumberGenerator()
    queues.updateActive { $0.setShuffle(!$0.shuffle, using: &rng) }
  }

  func cycleRepeat() {
    queues.updateActive {
      switch $0.repeatMode {
      case .off: $0.repeatMode = .all
      case .all: $0.repeatMode = .one
      case .one: $0.repeatMode = .off
      }
    }
  }

  func noteListening(_ seconds: TimeInterval) {
    guard isLoaded, let track = currentTrack else { return }
    listened += seconds
    history.addListening(seconds)
    if !markedRecent, listened >= Self.recentAfter {
      markedRecent = true
      history.markStarted(track.id)
    }
    if !playCounted, duration > 0, listened >= duration / 2 { countPlay(track) }
  }

  private func countPlay(_ track: Track) {
    playCounted = true
    markedRecent = true
    history.recordPlay(track.id)
  }

  func trackDidEnd() {
    if isCrossfadingTransition || engine.isCrossfading {
      return
    }
    isCrossfadingTransition = false
    if isLoaded, !playCounted, let track = currentTrack { countPlay(track) }
    let stopAfter = sleepMode == .endOfTrack
    if stopAfter { setSleep(.off) }
    var advanced: String?
    queues.updateActive { advanced = $0.next(auto: true) }
    if advanced != nil {
      startCurrent(autoplay: !stopAfter)
    } else {
      engine.pause()
      engine.seek(to: 0)
      isPlaying = false
      currentTime = 0
      persistPosition()
      updateNowPlaying()
    }
  }

  // MARK: Crossfade

  private func maybeTriggerAutoCrossfade() {
    guard crossfadeEnabled,
      !isCrossfadingTransition,
      isPlaying,
      isLoaded,
      sleepMode != .endOfTrack,
      queues.active?.repeatMode != .one,
      duration > crossfadeDuration + 1,
      (duration - currentTime) <= crossfadeDuration
    else { return }

    _ = attemptCrossfadeTransition(auto: true, fadeDuration: crossfadeDuration)
  }

  @discardableResult
  private func attemptCrossfadeTransition(auto: Bool, fadeDuration: TimeInterval) -> Bool {
    guard let activeQueue = queues.active else { return false }
    var previewQueue = activeQueue
    guard let nextID = previewQueue.next(auto: auto),
      nextID != currentTrack?.id,
      let nextTrack = library.track(nextID),
      let nextURL = library.url(for: nextTrack)
    else { return false }

    let outgoingTrack = currentTrack
    let outgoingCounted = playCounted
    isCrossfadingTransition = true

    engine.crossfade(
      to: nextURL,
      duration: fadeDuration,
      onSwitched: { [weak self] newDuration in
        guard let self else { return }
        if !outgoingCounted, let outgoingTrack {
          self.countPlay(outgoingTrack)
        }
        self.queues.updateActive { _ = $0.next(auto: auto) }
        self.currentTrack = nextTrack
        self.duration = newDuration
        self.currentTime = self.engine.currentTime
        self.queues.setActivePosition(self.currentTime)
        self.listened = 0
        self.playCounted = false
        self.markedRecent = false
        self.isLoaded = true
        self.isCrossfadingTransition = false
        self.updateNowPlaying()
        self.onTrackChangedNotification?(nextTrack, self.isPlaying)
      },
      onFailed: { [weak self] in
        self?.isCrossfadingTransition = false
      }
    )
    return true
  }

  // MARK: Queues

  func playTrack(inQueue queueID: UUID, at index: Int) {
    guard let queue = queues.queues.first(where: { $0.id == queueID }),
      queue.trackIDs.indices.contains(index)
    else { return }
    errorMessage = nil
    if queueID != queues.activeID {
      persistPosition()
      queues.setActive(queueID)
    }
    queues.updateActive { $0.jump(to: index) }
    startCurrent(autoplay: true)
  }

  func switchQueue(to id: UUID) {
    guard id != queues.activeID else { return }
    let wasPlaying = isPlaying
    persistPosition()
    queues.setActive(id)
    errorMessage = nil
    startCurrent(autoplay: wasPlaying, at: queues.active?.position ?? 0)
  }

  func deleteQueue(_ id: UUID) {
    _ = deleteQueueWithUndo(id)
  }

  @discardableResult
  func deleteQueueWithUndo(_ id: UUID) -> DeletedQueueEntry? {
    guard queues.queues.contains(where: { $0.id == id }) else {
      return nil
    }
    let wasActive = id == queues.activeID
    let wasPlaying = wasActive && isPlaying
    if wasActive {
      queues.setActivePosition(bestCurrentPosition())
    }
    guard let record = queues.deleteQueueWithUndo(id) else { return nil }
    if wasActive {
      if queues.active != nil {
        pauseAndLoadFallbackAfterQueueRemoval()
      } else {
        clearPlayback()
      }
    }
    return DeletedQueueEntry(
      record: record,
      wasPlaying: wasPlaying
    )
  }

  func restoreDeletedQueue(_ entry: DeletedQueueEntry) {
    guard !queues.queues.contains(where: { $0.id == entry.record.queue.id }) else { return }
    if entry.wasActive {
      persistPosition()
    }
    queues.restoreDeletedQueue(entry.record)
    if entry.wasActive {
      errorMessage = nil
      startCurrent(autoplay: entry.wasPlaying, at: entry.record.queue.position)
    }
  }

  private func pauseAndLoadFallbackAfterQueueRemoval() {
    isCrossfadingTransition = false
    engine.unload()
    isLoaded = false
    isPlaying = false
    errorMessage = nil
    if let activeQueue = queues.active, activeQueue.currentTrackID != nil {
      if !loadCurrent(autoplay: false, at: activeQueue.position) {
        clearPlayback()
      }
    } else {
      clearPlayback()
    }
  }

  func removeFromQueue(at index: Int, inQueue queueID: UUID? = nil) {
    guard let target = queueID ?? queues.viewedQueueID else { return }
    if target == queues.activeID {
      let removingCurrent = index == queues.active?.currentIndex
      let wasPlaying = isPlaying
      queues.updateActive { $0.remove(at: index) }
      if removingCurrent { startCurrent(autoplay: wasPlaying) }
    } else {
      queues.update(target) { $0.remove(at: index) }
    }
  }

  func removeFromQueueWithUndo(at index: Int, inQueue queueID: UUID? = nil) -> RemovedQueueEntry? {
    guard let target = queueID ?? queues.viewedQueueID,
      let targetQueue = queues.queues.first(where: { $0.id == target }),
      targetQueue.trackIDs.indices.contains(index)
    else {
      return nil
    }
    let trackID = targetQueue.trackIDs[index]
    let wasCurrent = (target == queues.activeID && index == targetQueue.currentIndex)
    let wasPlaying = isPlaying
    let pos = (wasCurrent && isLoaded) ? engine.currentTime : targetQueue.position
    let entry = RemovedQueueEntry(
      queueID: target,
      trackID: trackID,
      index: index,
      wasCurrent: wasCurrent,
      position: pos,
      wasPlaying: wasPlaying
    )
    removeFromQueue(at: index, inQueue: target)
    return entry
  }

  func restoreToQueue(_ entry: RemovedQueueEntry) {
    guard queues.queues.contains(where: { $0.id == entry.queueID }) else { return }
    queues.update(entry.queueID) {
      $0.restore(
        at: entry.index,
        trackID: entry.trackID,
        makeCurrent: entry.wasCurrent,
        restoredPosition: entry.position
      )
    }
    if entry.wasCurrent && entry.queueID == queues.activeID {
      startCurrent(autoplay: entry.wasPlaying, at: entry.position)
    }
  }

  func moveInQueue(from source: IndexSet, to destination: Int, inQueue queueID: UUID? = nil) {
    guard let target = queueID ?? queues.viewedQueueID else { return }
    queues.update(target) { $0.move(from: source, to: destination) }
  }

  func sortActiveQueue(by order: TrackSortOrder) {
    guard let activeID = queues.activeID else { return }
    sortQueue(activeID, by: order)
  }

  func sortQueue(_ queueID: UUID? = nil, by order: TrackSortOrder) {
    guard let target = queueID ?? queues.viewedQueueID,
      let queue = queues.queues.first(where: { $0.id == target })
    else { return }
    var map = Dictionary(
      library.tracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    for id in queue.trackIDs where map[id] == nil {
      if let track = library.track(id) {
        map[id] = track
      }
    }
    let history = self.history
    queues.update(target) {
      $0.sort(
        by: order,
        tracksByID: map,
        playCount: { history.count(for: $0) },
        lastPlayed: { history.lastPlayed(for: $0) }
      )
    }
  }

  func toggleMute() {
    if isMuted {
      isMuted = false
      if volume <= 0 {
        volume = preMuteVolume > 0 ? preMuteVolume : 0.5
      }
    } else {
      if volume > 0 { preMuteVolume = volume }
      isMuted = true
    }
  }

  private static func clampVolume(_ value: Float) -> Float {
    guard value.isFinite else { return 1.0 }
    return min(max(value, 0), 1)
  }

  private static func clampCrossfadeDuration(_ value: TimeInterval) -> TimeInterval {
    guard value.isFinite else { return 4 }
    return min(max(value.rounded(), crossfadeRange.lowerBound), crossfadeRange.upperBound)
  }

  private func applyEffectiveVolume() {
    engine.outputVolume = isMuted ? 0 : volume
  }

  private func syncCrossfadeConfig() {
    engine.setCrossfadeConfig(
      CrossfadeConfig(isEnabled: crossfadeEnabled, duration: crossfadeDuration)
    )
  }

  private func persistSettings() {
    let file = PlayerSettingsFile(
      enabled: eq.enabled,
      preamp: eq.preamp,
      gains: eq.gains,
      presetName: eq.presetName,
      volume: volume,
      isMuted: isMuted,
      crossfadeEnabled: crossfadeEnabled,
      crossfadeDuration: crossfadeDuration
    )
    try? Persistence.save(file, to: settingsURL)
  }

  func clearQueue(_ id: UUID? = nil) {
    guard let target = id ?? queues.activeID else { return }
    if target == queues.activeID {
      queues.updateActive { $0.replace(with: [], startAt: 0) }
      clearPlayback()
    } else {
      queues.update(target) { $0.replace(with: [], startAt: 0) }
    }
  }

  func restoreQueue(_ snapshot: PlayQueue, autoplay: Bool = false) {
    queues.update(snapshot.id) { $0 = snapshot }
    if snapshot.id == queues.activeID {
      startCurrent(autoplay: autoplay, at: snapshot.position)
    }
  }

  private func prepareForDeletingTracks(_ ids: Set<String>) {
    guard let current = currentTrack, ids.contains(current.id) else { return }
    clearPlayback()
  }

  private func trackUpdated(_ track: Track) {
    guard currentTrack?.id == track.id else { return }
    currentTrack = track
    updateNowPlaying()
  }

  private func syncFolderQueue(name: String, trackIDs: [String]) {
    syncQueuePreservingPlayback(name: name, trackIDs: trackIDs)
  }

  private func syncQueuePreservingPlayback(name: String, trackIDs: [String]) {
    let previousCurrentID = queues.active?.currentTrackID
    let wasPlaying = isPlaying
    let queueID = queues.createOrReplaceQueue(named: name, trackIDs: trackIDs, startAt: nil)
    if queueID == queues.activeID, queues.active?.currentTrackID != previousCurrentID {
      startCurrent(autoplay: wasPlaying)
    }
  }

  private func tracksRemoved(_ ids: Set<String>) {
    let currentRemoved = currentTrack.map { ids.contains($0.id) } ?? false
    let wasPlaying = isPlaying
    queues.removeTracks(ids)
    history.removeTracks(ids)
    if currentRemoved { startCurrent(autoplay: wasPlaying) }
  }

  func tracksRemapped(_ map: [String: String]) {
    guard !map.isEmpty else { return }
    queues.remapTracks(map)
    history.remapTracks(map)
    if let current = currentTrack,
      let newID = map[current.id],
      let updated = library.track(newID)
    {
      currentTrack = updated
      updateNowPlaying()
    }
  }

  // MARK: Persistence

  func restore() {
    guard let activeQueue = queues.active else {
      clearPlayback()
      return
    }
    _ = loadCurrent(autoplay: false, at: activeQueue.position)
  }

  func persistPosition(flush: Bool = true) {
    guard isLoaded else { return }
    queues.setActivePosition(engine.currentTime)
    if flush {
      queues.save()
      history.save()
    }
  }

  private func tick() {
    guard isPlaying else { return }
    if !engine.isPlaying {
      let pos = bestCurrentPosition()
      isPlaying = false
      currentTime = pos
      queues.setActivePosition(pos)
      updateNowPlaying()
      return
    }
    currentTime = engine.currentTime
    noteListening(Self.tickInterval)
    maybeTriggerAutoCrossfade()
    tickCount += 1
    if tickCount % 20 == 0 { persistPosition(flush: tickCount % 120 == 0) }
  }

  func reconcileOnForeground() {
    if isPlaying && !engine.isPlaying {
      let pos = bestCurrentPosition()
      isPlaying = false
      currentTime = pos
      queues.setActivePosition(pos)
      updateNowPlaying()
    }
    if isLoaded && !engine.hasLoadedMedia {
      isLoaded = false
    }
  }

  // MARK: Sleep timer

  func setSleep(_ mode: SleepMode) {
    sleepTask?.cancel()
    sleepTask = nil
    sleepMode = mode
    guard case .until(let date) = mode else { return }
    sleepTask = Task { [weak self] in
      let delay = max(date.timeIntervalSinceNow, 0)
      try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
      guard !Task.isCancelled, let self else { return }
      self.sleepMode = .off
      self.pause()
    }
  }

  // MARK: System integration

  private func observeSystem() {}

  private func registerRemoteCommands() {
    let center = MPRemoteCommandCenter.shared()
    func add(
      _ command: MPRemoteCommand,
      _ action: @escaping @MainActor (PlayerController, MPRemoteCommandEvent) -> Void
    ) {
      command.isEnabled = true
      commandTargets.append((command, command.addTarget(handler: Self.handler(self, action))))
    }
    add(center.playCommand) { player, _ in player.resume() }
    add(center.pauseCommand) { player, _ in player.pause() }
    add(center.togglePlayPauseCommand) { player, _ in player.togglePlayPause() }
    add(center.nextTrackCommand) { player, _ in player.next() }
    add(center.previousTrackCommand) { player, _ in player.previous() }
    add(center.changePlaybackPositionCommand) { player, event in
      if let event = event as? MPChangePlaybackPositionCommandEvent {
        player.seek(to: event.positionTime)
      }
    }
  }

  private nonisolated static func handler(
    _ player: PlayerController,
    _ action: @escaping @MainActor (PlayerController, MPRemoteCommandEvent) -> Void
  ) -> (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
    let target = player
    return { event in
      Task { @MainActor in
        action(target, event)
      }
      return .success
    }
  }

  private nonisolated static func makeArtwork(_ image: NSImage) -> MPMediaItemArtwork {
    MPMediaItemArtwork(boundsSize: image.size) { _ in image }
  }

  private func updateNowPlaying() {
    guard let track = currentTrack else {
      MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
      return
    }
    var info: [String: Any] = [
      MPMediaItemPropertyTitle: track.title,
      MPMediaItemPropertyArtist: track.artist,
      MPMediaItemPropertyAlbumTitle: track.album,
      MPMediaItemPropertyPlaybackDuration: duration,
      MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
      MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
    ]
    if let key = track.artworkKey, let image = library.artwork.image(forKey: key) {
      info[MPMediaItemPropertyArtwork] = Self.makeArtwork(image)
    }
    MPNowPlayingInfoCenter.default().nowPlayingInfo = info
  }
}

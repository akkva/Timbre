import AVFoundation

struct CrossfadeConfig: Equatable, Sendable {
  var isEnabled: Bool = false
  var duration: TimeInterval = 4
}

@MainActor
final class AudioEngine {
  private static var activeInstances: [ObjectIdentifier: AudioEngine] = [:]

  private final class Deck {
    let player = AVAudioPlayerNode()
    let mixer = AVAudioMixerNode()
    var file: AVAudioFile?
    var loadedFileURL: URL?
    var seekFrame: AVAudioFramePosition = 0
    var lastKnownFrame: AVAudioFramePosition = 0
    var isScheduled = false
    var generation = 0
  }

  var onTrackEnded: (() -> Void)?
  var onIsPlayingChanged: ((Bool) -> Void)?
  var startEngineOverride: (() throws -> Void)?

  private(set) var duration: TimeInterval = 0
  private(set) var isPlaying = false
  var outputVolume: Float = 1.0 {
    didSet {
      let clamped = min(max(outputVolume.isFinite ? outputVolume : 1.0, 0), 1)
      if outputVolume != clamped {
        outputVolume = clamped
        return
      }
      applyOutputVolume()
    }
  }

  private let engine = AVAudioEngine()
  private let deckA = Deck()
  private let deckB = Deck()
  private var useDeckA = true
  private var activeDeck: Deck { useDeckA ? deckA : deckB }
  private var standbyDeck: Deck { useDeckA ? deckB : deckA }

  private let converter = AVAudioMixerNode()
  private let eq = AVAudioUnitEQ(numberOfBands: EQSettings.frequencies.count)
  private var eqSettings: EQSettings = EQSettings()
  private var crossfadeConfig = CrossfadeConfig()
  private var engineNeedsRebuild = false

  private var fadeTask: Task<Void, Never>?
  private var fadeGeneration = 0

  lazy var renderedFrames: () -> AVAudioFramePosition? = { [unowned self] in
    let deck = self.activeDeck
    guard let nodeTime = deck.player.lastRenderTime,
      let playerTime = deck.player.playerTime(forNodeTime: nodeTime)
    else {
      return nil
    }
    return playerTime.sampleTime
  }
  private var configObserver: NSObjectProtocol?

  init() {
    Self.activeInstances[ObjectIdentifier(self)] = self
    engine.attach(deckA.player)
    engine.attach(deckA.mixer)
    engine.attach(deckB.player)
    engine.attach(deckB.mixer)
    engine.attach(converter)
    engine.attach(eq)

    connectMainGraph()

    deckA.mixer.outputVolume = 1.0
    deckB.mixer.outputVolume = 0.0

    for (index, band) in eq.bands.enumerated() {
      band.filterType = .parametric
      band.frequency = EQSettings.frequencies[index]
      band.bandwidth = 1.0
      band.gain = 0
      band.bypass = false
    }
    eq.bypass = true
    applyOutputVolume()

    configObserver = NotificationCenter.default.addObserver(
      forName: .AVAudioEngineConfigurationChange,
      object: engine,
      queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.handleConfigurationChange() }
    }
  }

  deinit {
    fadeTask?.cancel()
    if let observer = configObserver {
      NotificationCenter.default.removeObserver(observer)
    }
    let id = ObjectIdentifier(self)
    Task { @MainActor in
      AudioEngine.activeInstances.removeValue(forKey: id)
    }
  }

  private func connectMainGraph() {
    let hardwareRate = engine.outputNode.outputFormat(forBus: 0).sampleRate
    let chain = AVAudioFormat(
      standardFormatWithSampleRate: hardwareRate > 0 ? hardwareRate : 44100, channels: 2)
    engine.connect(deckA.mixer, to: converter, format: chain)
    engine.connect(deckB.mixer, to: converter, format: chain)
    engine.connect(converter, to: eq, format: chain)
    engine.connect(eq, to: engine.mainMixerNode, format: chain)
  }

  private var sampleRate: Double { activeDeck.file?.processingFormat.sampleRate ?? 44100 }

  private var currentFrame: AVAudioFramePosition {
    let deck = activeDeck
    guard let file = deck.file else { return 0 }
    guard isPlaying else { return deck.seekFrame }
    if let rendered = renderedFrames() {
      deck.lastKnownFrame = min(max(deck.seekFrame + rendered, 0), file.length)
    }
    return deck.lastKnownFrame
  }

  var isEngineRunning: Bool { engine.isRunning }

  var hasLoadedMedia: Bool { activeDeck.file != nil }

  var isCrossfading: Bool { fadeTask != nil }

  private func setIsPlaying(_ newValue: Bool) {
    guard isPlaying != newValue else { return }
    isPlaying = newValue
    onIsPlayingChanged?(newValue)
  }

  var currentTime: TimeInterval {
    Double(currentFrame) / sampleRate
  }

  func setCrossfadeConfig(_ config: CrossfadeConfig) {
    var clamped = config
    clamped.duration = min(max(config.duration.isFinite ? config.duration : 4, 1), 12)
    crossfadeConfig = clamped
  }

  func cancelCrossfade(restoreVolumes: Bool = true) {
    fadeGeneration += 1
    fadeTask?.cancel()
    fadeTask = nil
    resetDeck(standbyDeck)
    if restoreVolumes {
      activeDeck.mixer.outputVolume = 1.0
      standbyDeck.mixer.outputVolume = 0.0
    }
  }

  private func resetDeck(_ deck: Deck) {
    deck.generation += 1
    if deck.isScheduled {
      deck.player.stop()
    }
    deck.isScheduled = false
    deck.file = nil
    deck.loadedFileURL = nil
    deck.seekFrame = 0
    deck.lastKnownFrame = 0
    deck.mixer.outputVolume = 0.0
  }

  func load(url: URL) throws {
    unload()
    if engineNeedsRebuild {
      try? rebuildAudioGraph(reopenFile: false)
    }
    let deck = activeDeck
    let opened = try AVAudioFile(forReading: url)
    let format = opened.processingFormat
    engine.disconnectNodeOutput(deck.player)
    engine.connect(deck.player, to: deck.mixer, format: format)
    deck.file = opened
    deck.loadedFileURL = url
    deck.seekFrame = 0
    deck.lastKnownFrame = 0
    deck.mixer.outputVolume = 1.0
    standbyDeck.mixer.outputVolume = 0.0
    duration = Double(opened.length) / format.sampleRate
  }

  func unload() {
    cancelCrossfade(restoreVolumes: false)
    resetDeck(deckA)
    resetDeck(deckB)
    activeDeck.mixer.outputVolume = 1.0
    duration = 0
    setIsPlaying(false)
    stopRendering()
  }

  private func stopRendering() {
    if engine.isRunning { engine.pause() }
  }

  private func startUnderlyingEngine() throws {
    if let startEngineOverride {
      try startEngineOverride()
      return
    }
    if !engine.isRunning {
      try engine.start()
    }
  }

  private func rebuildAudioGraph(reopenFile: Bool) throws {
    cancelCrossfade(restoreVolumes: false)
    abandonSchedule(for: activeDeck)
    resetDeck(standbyDeck)
    engine.stop()
    engine.reset()

    connectMainGraph()
    apply(eqSettings)
    applyOutputVolume()

    let deck = activeDeck
    if reopenFile, let url = deck.loadedFileURL {
      let reopened = try AVAudioFile(forReading: url)
      deck.file = reopened
      duration = Double(reopened.length) / reopened.processingFormat.sampleRate
      deck.seekFrame = min(max(deck.seekFrame, 0), reopened.length)
      deck.lastKnownFrame = deck.seekFrame
    }
    if let currentFile = deck.file {
      engine.disconnectNodeOutput(deck.player)
      engine.connect(deck.player, to: deck.mixer, format: currentFile.processingFormat)
    }
    deck.mixer.outputVolume = 1.0
    standbyDeck.mixer.outputVolume = 0.0
    engineNeedsRebuild = false
  }

  func handleMediaServicesReset() {
    cancelCrossfade(restoreVolumes: false)
    let frame = currentFrame
    let deck = activeDeck
    abandonSchedule(for: deck)
    deck.seekFrame = frame
    deck.lastKnownFrame = frame
    engineNeedsRebuild = true
    setIsPlaying(false)
  }

  func play() {
    let deck = activeDeck
    guard var currentFile = deck.file, !isPlaying else { return }
    if deck.seekFrame >= currentFile.length { deck.seekFrame = 0 }
    if engineNeedsRebuild {
      do {
        try rebuildAudioGraph(reopenFile: true)
        guard let reopened = activeDeck.file else { return }
        currentFile = reopened
      } catch {
        engineNeedsRebuild = true
        return
      }
    }
    do {
      try startUnderlyingEngine()
    } catch {
      do {
        try rebuildAudioGraph(reopenFile: true)
        guard let reopened = activeDeck.file else { return }
        currentFile = reopened
        try startUnderlyingEngine()
      } catch {
        engineNeedsRebuild = true
        return
      }
    }
    let active = activeDeck
    if active.seekFrame >= currentFile.length { active.seekFrame = 0 }
    active.lastKnownFrame = active.seekFrame
    active.mixer.outputVolume = 1.0
    standbyDeck.mixer.outputVolume = 0.0
    if !active.isScheduled { schedule(deck: active, from: active.seekFrame) }
    active.player.play()
    setIsPlaying(true)
  }

  func pause() {
    cancelCrossfade(restoreVolumes: true)
    let deck = activeDeck
    if isPlaying {
      let frame = currentFrame
      abandonSchedule(for: deck)
      deck.seekFrame = frame
      deck.lastKnownFrame = frame
      setIsPlaying(false)
    }
    stopRendering()
  }

  func seek(to time: TimeInterval) {
    cancelCrossfade(restoreVolumes: true)
    let deck = activeDeck
    guard let file = deck.file else { return }
    let wasPlaying = isPlaying
    let target = AVAudioFramePosition((time.isFinite ? time : 0) * sampleRate)
    abandonSchedule(for: deck)
    deck.seekFrame = min(max(target, 0), file.length)
    deck.lastKnownFrame = deck.seekFrame
    guard wasPlaying else { return }
    if deck.seekFrame >= file.length {
      setIsPlaying(false)
      stopRendering()
      onTrackEnded?()
    } else {
      if engineNeedsRebuild || !engine.isRunning {
        do {
          if engineNeedsRebuild {
            try rebuildAudioGraph(reopenFile: true)
          }
          try startUnderlyingEngine()
        } catch {
          do {
            try rebuildAudioGraph(reopenFile: true)
            try startUnderlyingEngine()
          } catch {
            engineNeedsRebuild = true
            setIsPlaying(false)
            return
          }
        }
      }
      let current = activeDeck
      current.mixer.outputVolume = 1.0
      schedule(deck: current, from: current.seekFrame)
      current.player.play()
    }
  }

  func crossfade(
    to url: URL,
    duration fadeDuration: TimeInterval,
    onSwitched: @escaping @MainActor (TimeInterval) -> Void,
    onFailed: @escaping @MainActor () -> Void
  ) {
    guard isPlaying else {
      onFailed()
      return
    }
    let clampedFade = min(max(fadeDuration.isFinite ? fadeDuration : 4, 0.2), 12)
    cancelCrossfade(restoreVolumes: false)

    let outgoing = activeDeck
    let incoming = standbyDeck

    if engineNeedsRebuild {
      do {
        try rebuildAudioGraph(reopenFile: true)
      } catch {
        engineNeedsRebuild = true
        onFailed()
        return
      }
    }

    let opened: AVAudioFile
    do {
      try startUnderlyingEngine()
      opened = try AVAudioFile(forReading: url)
    } catch {
      onFailed()
      return
    }

    let format = opened.processingFormat
    let newTrackDuration = Double(opened.length) / format.sampleRate
    guard opened.length > 0, newTrackDuration.isFinite, newTrackDuration > 0 else {
      onFailed()
      return
    }

    engine.disconnectNodeOutput(incoming.player)
    engine.connect(incoming.player, to: incoming.mixer, format: format)

    incoming.file = opened
    incoming.loadedFileURL = url
    incoming.seekFrame = 0
    incoming.lastKnownFrame = 0
    incoming.mixer.outputVolume = 0.0
    schedule(deck: incoming, from: 0)
    incoming.player.play()

    let fadeToken = fadeGeneration
    let startTime = CACurrentMediaTime()

    fadeTask = Task { @MainActor [weak self] in
      while !Task.isCancelled {
        guard let self, self.fadeGeneration == fadeToken else { return }
        let elapsed = CACurrentMediaTime() - startTime
        let progress = min(max(elapsed / clampedFade, 0), 1)
        let angle = progress * Double.pi / 2
        outgoing.mixer.outputVolume = Float(cos(angle))
        incoming.mixer.outputVolume = Float(sin(angle))
        if progress >= 1 { break }
        try? await Task.sleep(nanoseconds: 30_000_000)
      }

      guard !Task.isCancelled, let self, self.fadeGeneration == fadeToken else { return }

      self.resetDeck(outgoing)
      incoming.mixer.outputVolume = 1.0
      self.useDeckA.toggle()
      self.duration = newTrackDuration
      self.fadeTask = nil
      onSwitched(newTrackDuration)
    }
  }

  private func abandonSchedule(for deck: Deck) {
    deck.generation += 1
    if deck.isScheduled { deck.player.stop() }
    deck.isScheduled = false
  }

  private func schedule(deck: Deck, from frame: AVAudioFramePosition) {
    guard let file = deck.file, frame < file.length else { return }
    deck.lastKnownFrame = frame
    deck.generation += 1
    let token = deck.generation
    let isDeckA = (deck === deckA)
    deck.player.scheduleSegment(
      file,
      startingFrame: frame,
      frameCount: AVAudioFrameCount(file.length - frame),
      at: nil,
      completionCallbackType: .dataPlayedBack,
      completionHandler: Self.makeCompletion(
        id: ObjectIdentifier(self),
        isDeckA: isDeckA,
        token: token
      )
    )
    deck.isScheduled = true
  }

  private nonisolated static func makeCompletion(
    id: ObjectIdentifier,
    isDeckA: Bool,
    token: Int
  ) -> AVAudioPlayerNodeCompletionHandler {
    { _ in
      Task { @MainActor in
        guard let engine = activeInstances[id] else { return }
        guard engine.fadeTask == nil else { return }
        let targetDeck = isDeckA ? engine.deckA : engine.deckB
        guard engine.activeDeck === targetDeck, targetDeck.generation == token else { return }
        engine.finishTrack()
      }
    }
  }

  private func finishTrack() {
    cancelCrossfade(restoreVolumes: false)
    let deck = activeDeck
    guard let file = deck.file else { return }
    abandonSchedule(for: deck)
    deck.seekFrame = file.length
    deck.lastKnownFrame = file.length
    deck.mixer.outputVolume = 1.0
    standbyDeck.mixer.outputVolume = 0.0
    setIsPlaying(false)
    stopRendering()
    onTrackEnded?()
  }

  private func handleConfigurationChange() {
    cancelCrossfade(restoreVolumes: false)
    engineNeedsRebuild = true
    let deck = activeDeck
    guard deck.file != nil else { return }
    let wasPlaying = isPlaying
    let frame = currentFrame
    abandonSchedule(for: deck)
    deck.seekFrame = frame
    deck.lastKnownFrame = frame
    setIsPlaying(false)
    if wasPlaying {
      play()
      if !isPlaying {
        onIsPlayingChanged?(false)
      }
    }
  }

  // MARK: Equalizer

  func apply(_ settings: EQSettings) {
    eqSettings = settings
    for (index, band) in eq.bands.enumerated() {
      let gain = index < settings.gains.count ? settings.gains[index] : 0
      band.gain = min(max(gain, EQSettings.gainRange.lowerBound), EQSettings.gainRange.upperBound)
    }
    eq.globalGain = min(
      max(settings.preamp, EQSettings.gainRange.lowerBound), EQSettings.gainRange.upperBound)
    eq.bypass = !settings.enabled
  }

  var bandGains: [Float] { eq.bands.map(\.gain) }
  var isEQBypassed: Bool { eq.bypass }

  private func applyOutputVolume() {
    let clamped = min(max(outputVolume.isFinite ? outputVolume : 1.0, 0), 1)
    engine.mainMixerNode.outputVolume = clamped
  }
}

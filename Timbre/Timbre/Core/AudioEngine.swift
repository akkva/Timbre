import AVFoundation

@MainActor
final class AudioEngine {
  private static var activeInstances: [ObjectIdentifier: AudioEngine] = [:]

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
  private let player = AVAudioPlayerNode()
  private let converter = AVAudioMixerNode()
  private let eq = AVAudioUnitEQ(numberOfBands: EQSettings.frequencies.count)
  private var file: AVAudioFile?
  private var loadedFileURL: URL?
  private var eqSettings: EQSettings = EQSettings()
  private var engineNeedsRebuild = false
  private var seekFrame: AVAudioFramePosition = 0
  private var lastKnownFrame: AVAudioFramePosition = 0
  private var isScheduled = false
  lazy var renderedFrames: () -> AVAudioFramePosition? = { [unowned self] in
    guard let nodeTime = player.lastRenderTime,
      let playerTime = player.playerTime(forNodeTime: nodeTime)
    else {
      return nil
    }
    return playerTime.sampleTime
  }
  private var generation = 0
  private var configObserver: NSObjectProtocol?

  init() {
    Self.activeInstances[ObjectIdentifier(self)] = self
    engine.attach(player)
    engine.attach(converter)
    engine.attach(eq)

    let hardwareRate = engine.outputNode.outputFormat(forBus: 0).sampleRate
    let chain = AVAudioFormat(
      standardFormatWithSampleRate: hardwareRate > 0 ? hardwareRate : 44100, channels: 2)
    engine.connect(converter, to: eq, format: chain)
    engine.connect(eq, to: engine.mainMixerNode, format: chain)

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
    if let observer = configObserver {
      NotificationCenter.default.removeObserver(observer)
    }
    let id = ObjectIdentifier(self)
    Task { @MainActor in
      AudioEngine.activeInstances.removeValue(forKey: id)
    }
  }

  private var sampleRate: Double { file?.processingFormat.sampleRate ?? 44100 }

  private var currentFrame: AVAudioFramePosition {
    guard let file else { return 0 }
    guard isPlaying else { return seekFrame }
    if let rendered = renderedFrames() {
      lastKnownFrame = min(max(seekFrame + rendered, 0), file.length)
    }
    return lastKnownFrame
  }

  var isEngineRunning: Bool { engine.isRunning }

  var hasLoadedMedia: Bool { file != nil }

  private func setIsPlaying(_ newValue: Bool) {
    guard isPlaying != newValue else { return }
    isPlaying = newValue
    onIsPlayingChanged?(newValue)
  }

  var currentTime: TimeInterval {
    Double(currentFrame) / sampleRate
  }

  func load(url: URL) throws {
    unload()
    if engineNeedsRebuild {
      try? rebuildAudioGraph(reopenFile: false)
    }
    let opened = try AVAudioFile(forReading: url)
    let format = opened.processingFormat
    engine.disconnectNodeOutput(player)
    engine.connect(player, to: converter, format: format)
    file = opened
    loadedFileURL = url
    duration = Double(opened.length) / format.sampleRate
    seekFrame = 0
    lastKnownFrame = 0
  }

  func unload() {
    abandonSchedule()
    file = nil
    loadedFileURL = nil
    duration = 0
    seekFrame = 0
    lastKnownFrame = 0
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
    abandonSchedule()
    engine.stop()
    engine.reset()

    let hardwareRate = engine.outputNode.outputFormat(forBus: 0).sampleRate
    let chain = AVAudioFormat(
      standardFormatWithSampleRate: hardwareRate > 0 ? hardwareRate : 44100, channels: 2)
    engine.connect(converter, to: eq, format: chain)
    engine.connect(eq, to: engine.mainMixerNode, format: chain)
    apply(eqSettings)
    applyOutputVolume()

    if reopenFile, let url = loadedFileURL {
      let reopened = try AVAudioFile(forReading: url)
      file = reopened
      duration = Double(reopened.length) / reopened.processingFormat.sampleRate
      seekFrame = min(max(seekFrame, 0), reopened.length)
      lastKnownFrame = seekFrame
    }
    if let currentFile = file {
      engine.disconnectNodeOutput(player)
      engine.connect(player, to: converter, format: currentFile.processingFormat)
    }
    engineNeedsRebuild = false
  }

  func handleMediaServicesReset() {
    let frame = currentFrame
    abandonSchedule()
    seekFrame = frame
    lastKnownFrame = frame
    engineNeedsRebuild = true
    setIsPlaying(false)
  }

  func play() {
    guard var currentFile = file, !isPlaying else { return }
    if seekFrame >= currentFile.length { seekFrame = 0 }
    if engineNeedsRebuild {
      do {
        try rebuildAudioGraph(reopenFile: true)
        guard let reopened = file else { return }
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
        guard let reopened = file else { return }
        currentFile = reopened
        try startUnderlyingEngine()
      } catch {
        engineNeedsRebuild = true
        return
      }
    }
    if seekFrame >= currentFile.length { seekFrame = 0 }
    lastKnownFrame = seekFrame
    if !isScheduled { schedule(from: seekFrame) }
    player.play()
    setIsPlaying(true)
  }

  func pause() {
    if isPlaying {
      let frame = currentFrame
      abandonSchedule()
      seekFrame = frame
      lastKnownFrame = frame
      setIsPlaying(false)
    }
    stopRendering()
  }

  func seek(to time: TimeInterval) {
    guard let file else { return }
    let wasPlaying = isPlaying
    let target = AVAudioFramePosition((time.isFinite ? time : 0) * sampleRate)
    abandonSchedule()
    seekFrame = min(max(target, 0), file.length)
    lastKnownFrame = seekFrame
    guard wasPlaying else { return }
    if seekFrame >= file.length {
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
      schedule(from: seekFrame)
      player.play()
    }
  }

  private func abandonSchedule() {
    generation += 1
    if isScheduled { player.stop() }
    isScheduled = false
  }

  private func schedule(from frame: AVAudioFramePosition) {
    guard let file, frame < file.length else { return }
    lastKnownFrame = frame
    player.scheduleSegment(
      file,
      startingFrame: frame,
      frameCount: AVAudioFrameCount(file.length - frame),
      at: nil,
      completionCallbackType: .dataPlayedBack,
      completionHandler: Self.makeCompletion(id: ObjectIdentifier(self), token: generation)
    )
    isScheduled = true
  }

  private nonisolated static func makeCompletion(id: ObjectIdentifier, token: Int)
    -> AVAudioPlayerNodeCompletionHandler
  {
    { _ in
      Task { @MainActor in
        guard let engine = activeInstances[id], engine.generation == token else { return }
        engine.finishTrack()
      }
    }
  }

  private func finishTrack() {
    guard let file else { return }
    abandonSchedule()
    seekFrame = file.length
    lastKnownFrame = file.length
    setIsPlaying(false)
    stopRendering()
    onTrackEnded?()
  }

  private func handleConfigurationChange() {
    engineNeedsRebuild = true
    guard file != nil else { return }
    let wasPlaying = isPlaying
    let frame = currentFrame
    abandonSchedule()
    seekFrame = frame
    lastKnownFrame = frame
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

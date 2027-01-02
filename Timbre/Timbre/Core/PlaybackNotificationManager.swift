import AppKit
import Foundation
import UserNotifications

@MainActor
final class PlaybackNotificationManager: NSObject, UNUserNotificationCenterDelegate {
  static let shared = PlaybackNotificationManager()

  enum ActionID {
    static let categoryTrackChanged = "TIMBRE_TRACK_CHANGED"
    static let nextTrack = "TIMBRE_ACTION_NEXT"
  }

  private enum UserInfoKey {
    static let trackID = "trackID"
  }

  weak var appModel: AppModel?

  private var isConfigured = false
  private var lastNotifiedTrackID: String?
  private var lastNotifyDate: Date = .distantPast
  private let minimumNotifyInterval: TimeInterval = 0.8

  private override init() {
    super.init()
  }

  func configure(appModel: AppModel) {
    self.appModel = appModel
    guard !isConfigured else { return }
    isConfigured = true

    let center = UNUserNotificationCenter.current()
    center.delegate = self
    registerCategories(center: center)
    requestAuthorizationIfNeeded(center: center)
  }

  private func registerCategories(center: UNUserNotificationCenter) {
    let skip = UNNotificationAction(
      identifier: ActionID.nextTrack,
      title: L10n.tr("Skip"),
      options: []
    )

    let category = UNNotificationCategory(
      identifier: ActionID.categoryTrackChanged,
      actions: [skip],
      intentIdentifiers: [],
      options: [.customDismissAction]
    )
    center.setNotificationCategories([category])
  }

  private func requestAuthorizationIfNeeded(center: UNUserNotificationCenter) {
    center.getNotificationSettings { settings in
      guard settings.authorizationStatus == .notDetermined else { return }
      center.requestAuthorization(options: [.alert]) { _, _ in }
    }
  }

  func notifyTrackChanged(
    track: Track,
    artwork: ArtworkCache,
    isPlaying: Bool,
    force: Bool = false
  ) {
    guard isConfigured else { return }

    let now = Date()
    if !force,
      lastNotifiedTrackID == track.id,
      now.timeIntervalSince(lastNotifyDate) < minimumNotifyInterval
    {
      return
    }
    lastNotifiedTrackID = track.id
    lastNotifyDate = now

    let content = UNMutableNotificationContent()
    content.title = track.title
    let artist = L10n.displayArtist(track.artist)
    content.subtitle = track.album.isEmpty ? artist : "\(artist) — \(track.album)"
    content.body = isPlaying ? L10n.tr("Now Playing") : L10n.tr("Paused")
    content.categoryIdentifier = ActionID.categoryTrackChanged
    content.userInfo = [UserInfoKey.trackID: track.id]
    content.threadIdentifier = "timbre.playback"

    if let key = track.artworkKey,
      let attachment = makeArtworkAttachment(forKey: key, cache: artwork)
    {
      content.attachments = [attachment]
    }

    let request = UNNotificationRequest(
      identifier: "timbre.now-playing",
      content: content,
      trigger: nil
    )

    let center = UNUserNotificationCenter.current()
    center.removeDeliveredNotifications(withIdentifiers: ["timbre.now-playing"])
    center.add(request) { _ in }
  }

  private func makeArtworkAttachment(
    forKey key: String,
    cache: ArtworkCache
  ) -> UNNotificationAttachment? {
    guard let data = cache.data(forKey: key), !data.isEmpty else { return nil }
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("TimbreNotificationArtwork", isDirectory: true)
    try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

    let fileURL = tempDir.appendingPathComponent("\(key).jpg")
    if !FileManager.default.fileExists(atPath: fileURL.path) {
      do {
        try data.write(to: fileURL, options: .atomic)
      } catch {
        return nil
      }
    }
    return try? UNNotificationAttachment(identifier: key, url: fileURL, options: nil)
  }

  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler([.banner, .list])
  }

  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let actionID = response.actionIdentifier

    Task { @MainActor in
      guard let model = self.appModel else {
        completionHandler()
        return
      }

      switch actionID {
      case ActionID.nextTrack:
        model.player.next()
      case UNNotificationDefaultActionIdentifier:
        model.restoreMainWindowIfNeeded()
      default:
        break
      }
      completionHandler()
    }
  }
}

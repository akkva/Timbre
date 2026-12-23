import Foundation
import Observation

struct DeletedQueueRecord: Sendable, Equatable {
  let queue: PlayQueue
  let index: Int
  let wasActive: Bool
  let wasViewed: Bool
}

@MainActor @Observable
final class QueueStore {
  private struct QueueFile: Codable {
    var queues: [PlayQueue]
    var activeID: UUID?
  }

  private(set) var queues: [PlayQueue]
  private(set) var activeID: UUID?
  private(set) var viewedQueueID: UUID?
  @ObservationIgnored private let fileURL: URL
  @ObservationIgnored var onQueuesChanged: ((Set<String>) -> Void)?

  init(directory: URL) {
    fileURL = directory.appendingPathComponent("queues.json")
    if let file = Persistence.load(QueueFile.self, from: fileURL) {
      queues = file.queues
      if let savedActiveID = file.activeID, file.queues.contains(where: { $0.id == savedActiveID })
      {
        activeID = savedActiveID
      } else {
        activeID = file.queues.first?.id
      }
    } else {
      queues = []
      activeID = nil
    }
    viewedQueueID = activeID ?? queues.first?.id
  }

  var playingQueueID: UUID? { activeID }
  var active: PlayQueue? {
    guard let activeID else { return nil }
    return queues.first { $0.id == activeID }
  }
  var viewed: PlayQueue? {
    if let viewedQueueID, let match = queues.first(where: { $0.id == viewedQueueID }) {
      return match
    }
    return active ?? queues.first
  }
  var allReferencedTrackIDs: Set<String> { Set(queues.flatMap(\.trackIDs)) }

  func save() {
    try? Persistence.save(QueueFile(queues: queues, activeID: activeID), to: fileURL)
  }

  private func saveAndNotify() {
    save()
    onQueuesChanged?(allReferencedTrackIDs)
  }

  func update(_ id: UUID, _ body: (inout PlayQueue) -> Void) {
    guard let index = queues.firstIndex(where: { $0.id == id }) else { return }
    body(&queues[index])
    saveAndNotify()
  }

  func setActivePosition(_ time: TimeInterval) {
    guard let activeID, let index = queues.firstIndex(where: { $0.id == activeID }) else { return }
    queues[index].position = time
  }

  func updateActive(_ body: (inout PlayQueue) -> Void) {
    guard let activeID else { return }
    update(activeID, body)
  }

  @discardableResult
  func ensureActiveQueue(name: String? = nil) -> UUID {
    if let activeID, queues.contains(where: { $0.id == activeID }) {
      return activeID
    }
    if let firstID = queues.first?.id {
      activeID = firstID
      if viewedQueueID == nil {
        viewedQueueID = firstID
      }
      save()
      return firstID
    }
    let newID = addQueue(name: name, activate: true)
    viewedQueueID = newID
    return newID
  }

  @discardableResult
  func addQueue(
    name: String?,
    trackIDs: [String] = [],
    startAt: Int = 0,
    activate: Bool = false
  ) -> UUID {
    var title = name?.trimmingCharacters(in: .whitespaces) ?? ""
    if title.isEmpty {
      let used = Set(queues.map(\.name))
      title = (1...).lazy.map { "Queue \($0)" }.first { !used.contains($0) }!
    }
    var queue = PlayQueue(name: title)
    if !trackIDs.isEmpty {
      queue.replace(with: trackIDs, startAt: startAt)
    }
    queues.append(queue)
    if activate || activeID == nil {
      activeID = queue.id
    }
    if viewedQueueID == nil {
      viewedQueueID = queue.id
    }
    if trackIDs.isEmpty {
      save()
    } else {
      saveAndNotify()
    }
    return queue.id
  }

  @discardableResult
  func createOrReplaceQueue(named name: String, trackIDs: [String], startAt: Int? = nil) -> UUID {
    let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !title.isEmpty else {
      let id = addQueue(name: nil)
      update(id) { $0.replace(with: trackIDs, startAt: startAt ?? 0) }
      return id
    }
    if let index = queues.firstIndex(where: { $0.name == title }) {
      if let startAt {
        queues[index].replace(with: trackIDs, startAt: startAt)
      } else if queues[index].id == activeID {
        queues[index].replacePreservingPlayback(with: trackIDs)
      } else {
        queues[index].replace(with: trackIDs, startAt: 0)
      }
      if activeID == nil {
        activeID = queues[index].id
      }
      if viewedQueueID == nil {
        viewedQueueID = queues[index].id
      }
      saveAndNotify()
      return queues[index].id
    }
    var queue = PlayQueue(name: title)
    queue.replace(with: trackIDs, startAt: startAt ?? 0)
    queues.append(queue)
    if activeID == nil {
      activeID = queue.id
    }
    if viewedQueueID == nil {
      viewedQueueID = queue.id
    }
    saveAndNotify()
    return queue.id
  }

  func rename(_ id: UUID, to name: String) {
    let title = name.trimmingCharacters(in: .whitespaces)
    guard !title.isEmpty else { return }
    update(id) { $0.name = title }
  }

  func delete(_ id: UUID) {
    _ = deleteQueueWithUndo(id)
  }

  @discardableResult
  func deleteQueueWithUndo(_ id: UUID) -> DeletedQueueRecord? {
    guard let index = queues.firstIndex(where: { $0.id == id }) else { return nil }
    let removed = queues.remove(at: index)
    let wasActive = activeID == id
    let wasViewed = viewedQueueID == id
    let fallbackID: UUID? = queues.isEmpty ? nil : queues[min(index, queues.count - 1)].id
    if wasActive { activeID = fallbackID }
    if wasViewed { viewedQueueID = fallbackID }
    saveAndNotify()
    return DeletedQueueRecord(
      queue: removed,
      index: index,
      wasActive: wasActive,
      wasViewed: wasViewed
    )
  }

  func restoreDeletedQueue(_ record: DeletedQueueRecord) {
    guard !queues.contains(where: { $0.id == record.queue.id }) else { return }
    let insertionIndex = min(max(record.index, 0), queues.count)
    queues.insert(record.queue, at: insertionIndex)
    if record.wasActive || activeID == nil {
      activeID = record.queue.id
    }
    if record.wasViewed || viewedQueueID == nil {
      viewedQueueID = record.queue.id
    }
    saveAndNotify()
  }

  func selectViewedQueue(_ id: UUID) {
    guard queues.contains(where: { $0.id == id }) else { return }
    viewedQueueID = id
  }

  func setActive(_ id: UUID) {
    guard queues.contains(where: { $0.id == id }) else { return }
    activeID = id
    save()
  }

  func removeTracks(_ ids: Set<String>) {
    for index in queues.indices {
      let valid = Set(queues[index].trackIDs).subtracting(ids)
      queues[index].removeTracks(notIn: valid)
    }
    saveAndNotify()
  }

  func remapTracks(_ map: [String: String]) {
    guard !map.isEmpty else { return }
    var changed = false
    for index in queues.indices {
      if queues[index].remapTracks(map) {
        changed = true
      }
    }
    if changed {
      saveAndNotify()
    }
  }
}

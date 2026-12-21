import SwiftUI

enum DeleteItemTarget: Identifiable {
  case track(
    track: Track,
    location: String,
    library: LibraryStore,
    lyricsStore: LyricsStore
  )
  case folder(
    rootID: UUID,
    path: String,
    name: String,
    location: String,
    songCount: Int,
    isCloud: Bool,
    isAppFolderRoot: Bool,
    library: LibraryStore,
    lyricsStore: LyricsStore,
    onCompleted: (() -> Void)?
  )

  var id: String {
    switch self {
    case .track(let track, _, _, _):
      return "track::\(track.id)"
    case .folder(let rootID, let path, _, _, _, _, _, _, _, _):
      return "folder::\(rootID.uuidString)::\(path)"
    }
  }
}

@MainActor @Observable
final class DeleteItemPrompt {
  var target: DeleteItemTarget?

  func confirmTrack(
    _ track: Track,
    library: LibraryStore,
    lyricsStore: LyricsStore
  ) {
    let location = library.displayLocation(for: track)
    target = .track(
      track: track,
      location: location,
      library: library,
      lyricsStore: lyricsStore
    )
  }

  func confirmFolder(
    rootID: UUID,
    path: String,
    name: String,
    songCount: Int,
    isCloud: Bool,
    isAppFolderRoot: Bool,
    library: LibraryStore,
    lyricsStore: LyricsStore,
    onCompleted: (() -> Void)? = nil
  ) {
    let location = library.displayLocation(forRoot: rootID, path: path)
    target = .folder(
      rootID: rootID,
      path: path,
      name: name,
      location: location,
      songCount: songCount,
      isCloud: isCloud,
      isAppFolderRoot: isAppFolderRoot,
      library: library,
      lyricsStore: lyricsStore,
      onCompleted: onCompleted
    )
  }
}

struct DeleteConfirmHostModifier: ViewModifier {
  @Environment(\.toastManager) private var toastManager
  @State private var prompt = DeleteItemPrompt()
  @State private var deleteError: String?

  func body(content: Content) -> some View {
    content
      .environment(prompt)
      .confirmationDialog(
        dialogTitle,
        isPresented: Binding(
          get: { prompt.target != nil },
          set: { if !$0 { prompt.target = nil } }
        ),
        titleVisibility: .visible,
        presenting: prompt.target
      ) { target in
        switch target {
        case .track(let track, _, let library, let lyricsStore):
          Button(L10n.tr("Move to Trash"), role: .destructive) {
            performTrackDiskDelete(track: track, library: library, lyricsStore: lyricsStore)
          }
          Button(L10n.tr("Cancel"), role: .cancel) {}

        case .folder(let rootID, let path, _, _, _, _, _, let library, _, let onCompleted):
          Button(L10n.tr("Remove from Library"), role: .destructive) {
            if path.isEmpty {
              library.removeRoot(rootID)
            } else {
              library.removeSubfolder(rootID: rootID, path: path)
            }
            toastManager.show(L10n.tr("Removed from library"), systemImage: "minus.circle")
            onCompleted?()
          }
          Button(L10n.tr("Cancel"), role: .cancel) {}
        }
      } message: { target in
        Text(dialogMessage(for: target))
      }
      .alert(
        L10n.tr("Couldn’t Delete"),
        isPresented: Binding(get: { deleteError != nil }, set: { if !$0 { deleteError = nil } })
      ) {
        Button(L10n.tr("OK"), role: .cancel) {}
      } message: {
        Text(deleteError ?? "")
      }
  }

  private var dialogTitle: String {
    switch prompt.target {
    case .track(let track, _, _, _):
      return L10n.tr("Remove “%@”?", track.title)
    case .folder(_, _, let name, _, _, _, _, _, _, _):
      return L10n.tr("Remove “%@”?", name)
    case nil:
      return ""
    }
  }

  private func dialogMessage(for target: DeleteItemTarget) -> String {
    switch target {
    case .track(let track, let location, _, _):
      let fileName = track.fileName
      return
        "\(L10n.tr("File Name")): \(fileName)\n\(L10n.tr("Location")): \(location)\n\n\(L10n.tr("Moves the file to the Trash."))"
    case .folder(_, _, let name, let location, let songCount, _, _, _, _, _):
      let countLine = L10n.songCount(songCount)
      return
        "\(L10n.tr("Folder")): \(name) (\(countLine))\n\(L10n.tr("Location")): \(location)\n\n\(L10n.tr("Its songs leave your library, playlists and queues. The files themselves are not deleted."))"
    }
  }

  private func performTrackDiskDelete(track: Track, library: LibraryStore, lyricsStore: LyricsStore)
  {
    do {
      try library.deleteTrackFile(track.id)
      lyricsStore.removeImported(trackID: track.id)
      NotificationCenter.default.post(name: .timbreLyricsDidChange, object: track.id)
      toastManager.show(L10n.tr("Moved to Trash"), systemImage: "trash")
    } catch {
      deleteError = error.localizedDescription
    }
  }
}

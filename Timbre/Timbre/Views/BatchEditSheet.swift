import SwiftUI

private struct BatchEditInlineNavTitleModifier: ViewModifier {
  func body(content: Content) -> some View {
    content
  }
}

struct BatchEditTarget: Identifiable {
  let id = UUID()
  let trackIDs: [String]
}

struct BatchEditSheet: View {
  let trackIDs: [String]
  private let explicitLibrary: LibraryStore?
  var onApplied: (() -> Void)? = nil

  @Environment(LibraryStore.self) private var envLibrary: LibraryStore?
  @Environment(\.themeManager) private var themeManager
  @Environment(\.toastManager) private var toastManager
  @Environment(\.dismiss) private var dismiss

  @State private var artistInput = ""
  @State private var albumInput = ""
  @State private var didInitialize = false

  init(
    trackIDs: [String],
    library: LibraryStore? = nil,
    onApplied: (() -> Void)? = nil
  ) {
    self.trackIDs = trackIDs
    self.explicitLibrary = library
    self.onApplied = onApplied
  }

  private var library: LibraryStore? { explicitLibrary ?? envLibrary }

  private var targetTracks: [Track] {
    guard let library else { return [] }
    var seen = Set<String>()
    var result: [Track] = []
    for id in trackIDs {
      guard seen.insert(id).inserted,
        let track = library.track(id)
      else {
        continue
      }
      result.append(track)
    }
    return result
  }

  private var uniformArtist: String? {
    let artists = Set(targetTracks.map(\.artist))
    return artists.count == 1 ? artists.first : nil
  }

  private var uniformAlbum: String? {
    let albums = Set(targetTracks.map(\.album))
    return albums.count == 1 ? albums.first : nil
  }

  private var effectiveArtist: String? {
    let trimmed = artistInput.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    if let uniformArtist, trimmed == uniformArtist {
      return nil
    }
    return trimmed
  }

  private var effectiveAlbum: String? {
    let trimmed = albumInput.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    if let uniformAlbum, trimmed == uniformAlbum {
      return nil
    }
    return trimmed
  }

  private var canApply: Bool {
    !targetTracks.isEmpty && (effectiveArtist != nil || effectiveAlbum != nil)
  }

  var body: some View {
    NavigationStack {
      Group {
        if let library {
          Form {
            Section {
              HStack(spacing: 12) {
                Image(systemName: "tag.fill")
                  .font(.title3)
                  .foregroundStyle(themeManager.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                  Text(L10n.tr("Editing %@ songs", String(targetTracks.count)))
                    .font(.subheadline.weight(.semibold))
                  Text(L10n.tr("Title, genre, and cover art are preserved."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
              }
              .padding(.vertical, 2)
            }

            Section {
              HStack(spacing: 12) {
                Text(L10n.tr("Artist"))
                  .foregroundStyle(.secondary)
                  .lineLimit(1)
                  .fixedSize(horizontal: true, vertical: false)
                  .frame(width: 64, alignment: .leading)
                TextField("", text: $artistInput)
                  .textFieldStyle(.plain)
                  .lineLimit(1)
                  .frame(maxWidth: .infinity, alignment: .leading)
              }
              .frame(height: 32)
              .padding(.horizontal, 6)

              HStack(spacing: 12) {
                Text(L10n.tr("Album"))
                  .foregroundStyle(.secondary)
                  .lineLimit(1)
                  .fixedSize(horizontal: true, vertical: false)
                  .frame(width: 64, alignment: .leading)
                TextField("", text: $albumInput)
                  .textFieldStyle(.plain)
                  .lineLimit(1)
                  .frame(maxWidth: .infinity, alignment: .leading)
              }
              .frame(height: 32)
              .padding(.horizontal, 6)
            } footer: {
              Text(L10n.tr("Leave a field blank to keep each song’s existing value."))
            }
          }
          .formStyle(.grouped)
          .scrollContentBackground(.hidden)
          .onAppear {
            initializeFieldsIfNeeded()
          }
          .onChange(of: trackIDs) { _, _ in
            didInitialize = false
            initializeFieldsIfNeeded()
          }
          .toolbar {
            ToolbarItem(placement: .cancellationAction) {
              Button(L10n.tr("Cancel")) { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
              Button(L10n.tr("Apply")) {
                let count = library.batchUpdateTrackMetadata(
                  ids: targetTracks.map(\.id),
                  artist: effectiveArtist,
                  album: effectiveAlbum
                )
                if count > 0 {
                  toastManager.show(
                    L10n.tr("Updated tags for %@", L10n.songCount(count)),
                    systemImage: "checkmark.circle.fill"
                  )
                }
                onApplied?()
                dismiss()
              }
              .disabled(!canApply)
            }
          }
        } else {
          ContentUnavailableView(
            L10n.tr("Song Unavailable"),
            systemImage: "music.note"
          )
          .toolbar {
            ToolbarItem(placement: .cancellationAction) {
              Button(L10n.tr("Close")) { dismiss() }
            }
          }
        }
      }
      .navigationTitle(L10n.tr("Edit Tags"))
      .modifier(BatchEditInlineNavTitleModifier())
    }
    .frame(minWidth: 460, idealWidth: 500, minHeight: 280, idealHeight: 320)
  }

  private func initializeFieldsIfNeeded() {
    guard !didInitialize else { return }
    artistInput = uniformArtist ?? ""
    albumInput = uniformAlbum ?? ""
    didInitialize = true
  }
}

struct BatchSelectionBottomBar: View {
  private static let floatingPlayerAvoidanceHeight: CGFloat = 75

  let selectedCount: Int
  let totalCount: Int
  let playlists: [Playlist]
  let onToggleSelectAll: () -> Void
  let onAddToFavourites: () -> Void
  var onRemoveFromFavourites: (() -> Void)? = nil
  let onAddToPlaylist: (UUID) -> Void
  let onCreatePlaylistAndAdd: () -> Void
  let onDelete: () -> Void
  let onDone: () -> Void

  @Environment(\.themeManager) private var themeManager

  var body: some View {
    let countLabel = Text(L10n.tr("%@ selected", String(selectedCount)))
      .font(.subheadline.weight(.medium))
      .foregroundStyle(.secondary)
      .lineLimit(1)
      .fixedSize(horizontal: true, vertical: false)

    let addToMenu = Menu {
      Button {
        onAddToFavourites()
      } label: {
        HStack {
          Image(systemName: "heart")
          Text(L10n.tr("Favourites"))
        }
      }

      if !playlists.isEmpty {
        Divider()
        ForEach(playlists) { playlist in
          Button {
            onAddToPlaylist(playlist.id)
          } label: {
            HStack {
              Image(systemName: "music.note.list")
              Text(playlist.name)
            }
          }
        }
      }

      Divider()

      Button {
        onCreatePlaylistAndAdd()
      } label: {
        HStack {
          Image(systemName: "plus")
          Text(L10n.tr("New Playlist"))
        }
      }
    } label: {
      Text(L10n.tr("Add to…"))
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
    }
    .buttonStyle(.bordered)
    .menuIndicator(.hidden)
    .controlSize(.small)
    .disabled(selectedCount == 0)

    let removeFromFavouritesButton: AnyView? = onRemoveFromFavourites.map { action in
      AnyView(
        Button(role: .destructive) {
          action()
        } label: {
          Text(L10n.tr("Remove from Favourites"))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(selectedCount == 0)
      )
    }

    let deleteButton = Button(role: .destructive) {
      onDelete()
    } label: {
      Text(L10n.tr("Delete"))
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
    }
    .buttonStyle(.bordered)
    .controlSize(.small)
    .disabled(selectedCount == 0)

    VStack(spacing: 0) {
      Divider()
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 8) {
          countLabel
          Spacer(minLength: 8)
          addToMenu
          if let removeFromFavouritesButton {
            removeFromFavouritesButton
          }
          deleteButton
        }
        VStack(spacing: 8) {
          HStack {
            countLabel
            Spacer(minLength: 8)
          }
          HStack(spacing: 8) {
            Spacer(minLength: 8)
            addToMenu
            if let removeFromFavouritesButton {
              removeFromFavouritesButton
            }
            deleteButton
          }
        }
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 10)

      Color.clear
        .frame(height: Self.floatingPlayerAvoidanceHeight)
        .allowsHitTesting(false)
    }
    .frame(maxWidth: .infinity)
    .background(.bar)
    .ignoresSafeArea(.container, edges: .bottom)
  }
}

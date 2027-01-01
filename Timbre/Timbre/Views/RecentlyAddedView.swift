import SwiftUI

enum RecentlyAddedWindow: String, CaseIterable, Identifiable {
  case all = "All"
  case days7 = "7 Days"
  case days30 = "30 Days"
  case days90 = "90 Days"

  var id: String { rawValue }
  var localizedTitle: String { L10n.tr(rawValue) }

  func cutoffDate(now: Date = .now) -> Date? {
    let calendar = Calendar.current
    return switch self {
    case .all: nil
    case .days7: calendar.date(byAdding: .day, value: -7, to: now)
    case .days30: calendar.date(byAdding: .day, value: -30, to: now)
    case .days90: calendar.date(byAdding: .day, value: -90, to: now)
    }
  }
}

struct RecentlyAddedView: View {
  @Environment(LibraryStore.self) private var library
  @AppStorage("recentlyAddedWindow") private var windowFilter: RecentlyAddedWindow = .all

  private var recentAlbums: [LibraryStore.Album] {
    guard let cutoff = windowFilter.cutoffDate() else { return library.albums }
    return library.albums.filter { album in
      let latest = library.tracks(album.trackIDs).map(\.dateAdded).max() ?? .distantPast
      return latest >= cutoff
    }
  }

  var body: some View {
    AlbumCollectionContainer(
      navTitle: "Recently Added",
      emptyTitle: "No Recently Added",
      emptySystemImage: "clock",
      emptyDescription: "Newly imported songs will appear here.",
      sourceAlbums: recentAlbums,
      isTopLevelActive: { $0.sidebarSelection == .recentlyAdded }
    ) {
      Section(L10n.tr("Time Range")) {
        ForEach(RecentlyAddedWindow.allCases) { option in
          Toggle(
            option.localizedTitle,
            isOn: Binding(
              get: { windowFilter == option },
              set: { if $0 { windowFilter = option } }
            )
          )
        }
      }
    }
  }
}

import SwiftUI

private struct LibraryInlineNavTitleModifier: ViewModifier {
  func body(content: Content) -> some View {
    content
  }
}

struct LibraryView: View {
  enum Section: String, CaseIterable, Identifiable {
    case songs = "Songs"
    case albums = "Albums"
    case artists = "Artists"
    case genres = "Genres"
    case playlists = "Playlists"
    var id: String { rawValue }

    @MainActor
    var localizedTitle: String { L10n.tr(rawValue) }

    var orderIndex: Int {
      switch self {
      case .songs: 0
      case .albums: 1
      case .artists: 2
      case .genres: 3
      case .playlists: 4
      }
    }

    static func isForward(from old: Section, to new: Section) -> Bool {
      new.orderIndex >= old.orderIndex
    }
  }

  @AppStorage("librarySection") private var storedSection: Section = .songs
  @Environment(\.appNavigation) private var navigation
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var transitionForward = true
  @State private var didRestoreStoredSection = false
  @State private var lastObservedSection: Section = .songs

  private func selectSection(_ newValue: Section) {
    guard newValue != navigation.librarySection else { return }
    if navigation.librarySection == .songs && newValue != .songs
      && navigation.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    {
      navigation.isSearchPresented = false
    }
    transitionForward = Section.isForward(from: navigation.librarySection, to: newValue)
    lastObservedSection = newValue
    storedSection = newValue
    withAnimation(TimbreMotion.viewSwitch(reduceMotion: reduceMotion)) {
      navigation.librarySection = newValue
    }
  }

  private var sectionSwitcher: some View {
    ContentSizedSegmentedControl(
      items: Section.allCases,
      selection: Binding(
        get: { navigation.librarySection },
        set: { selectSection($0) }
      ),
      title: { $0.localizedTitle },
      onSelect: { selectSection($0) }
    )
  }

  var body: some View {
    let transition = TimbreMotion.peerSwitchTransition(
      forward: transitionForward, reduceMotion: reduceMotion)
    ZStack {
      switch navigation.librarySection {
      case .songs:
        SongsView().transition(transition)
      case .albums:
        AlbumsView().transition(transition)
      case .artists:
        ArtistsView().transition(transition)
      case .genres:
        GenresView().transition(transition)
      case .playlists:
        PlaylistsView().transition(transition)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .clipped()
    .animation(
      TimbreMotion.viewSwitch(reduceMotion: reduceMotion), value: navigation.librarySection
    )
    .modifier(LibraryInlineNavTitleModifier())
    .onAppear {
      if !didRestoreStoredSection {
        didRestoreStoredSection = true
        if !navigation.isSearchPresented && navigation.libraryPath.isEmpty {
          navigation.librarySection = storedSection
        }
      }
      lastObservedSection = navigation.librarySection
    }
    .onChange(of: navigation.librarySection) { oldValue, newValue in
      guard oldValue != newValue else { return }
      if oldValue == .songs && newValue != .songs
        && navigation.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      {
        navigation.isSearchPresented = false
      }
      if lastObservedSection != newValue {
        transitionForward = Section.isForward(from: lastObservedSection, to: newValue)
        lastObservedSection = newValue
      }
      storedSection = newValue
    }
    .toolbar {
      ToolbarItem(placement: .principal) {
        sectionSwitcher
      }
    }
  }
}

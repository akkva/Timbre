import AppKit
import SwiftUI
import UniformTypeIdentifiers

private struct SettingsNavTitleDisplayModifier: ViewModifier {
  let isSheet: Bool

  func body(content: Content) -> some View {
    content
  }
}

struct SettingsView: View {
  var isSheet: Bool = false

  @Environment(\.themeManager) private var themeManager
  @Environment(\.languageManager) private var languageManager
  @Environment(LibraryStore.self) private var library
  @Environment(PlayerController.self) private var player
  @Environment(\.lyricsStore) private var lyricsStore
  @Environment(\.desktopLyricsController) private var desktopLyricsController
  @Environment(\.desktopLyricsToggleHandler) private var desktopLyricsToggleHandler
  @Environment(DeleteItemPrompt.self) private var deletePrompt
  @Environment(\.updateManager) private var updateManager
  @Environment(\.appNavigation) private var navigation
  @Environment(\.dismiss) private var dismiss
  @Environment(\.colorScheme) private var colorScheme

  @State private var showFolderImporter = false
  @State private var relocatingRootID: UUID?
  @State private var folderImportError: String?
  @State private var lyricsPreferences = LyricsPreferencesStore()
  @AppStorage(SyllableAnimationStyle.storageKey) private var syllableAnimationRaw =
    SyllableAnimationStyle.standard.rawValue
  @AppStorage(LyricsTranslationKeys.onlyCurrentLineTranslation) private
    var onlyCurrentLineTranslation = false
  @AppStorage(LyricsTranslationKeys.dimNonHighlightedLines) private var dimNonHighlightedLines =
    false
  @AppStorage("preventSystemSleepDuringPlayback") private var preventSystemSleepDuringPlayback =
    false
  @AppStorage(NowPlayingTransitionStyle.storageKey) private var nowPlayingTransitionRaw =
    NowPlayingTransitionStyle.crossfade.rawValue

  @State private var draftFontSize: Double?
  @State private var isEditingFontSize = false
  @State private var draftPanelWidth: Double?
  @State private var isEditingPanelWidth = false
  @State private var draftCrossfadeDuration: Double?
  @State private var isEditingCrossfadeDuration = false

  var body: some View {
    if isSheet {
      NavigationStack {
        formBody
          .toolbar {
            ToolbarItem(placement: .confirmationAction) {
              Button(L10n.tr("Done")) { dismiss() }
            }
          }
      }
      .applyTheme(themeManager)
    } else {
      formBody
    }
  }

  private var formBody: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        librarySectionCard
        appearanceSectionCard
        playbackSectionCard
        lyricsSectionCard
        artistSplittingSectionCard
        aboutSectionCard
        Spacer(minLength: 0)
      }
      .frame(maxWidth: .infinity, alignment: .topLeading)
      .padding(.horizontal, 20)
      .padding(.top, 16)
      .padding(.bottom, 24)
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      Color.clear
        .frame(height: SidebarRootView.floatingPlayerBottomClearance)
        .allowsHitTesting(false)
    }
    .overlay(alignment: .bottom) {
      SettingsBottomFadeMask(height: 96)
        .allowsHitTesting(false)
    }
    .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    .scrollContentBackground(.hidden)
    .background {
      if isSheet {
        ThemeBackdropView()
      }
    }
    .navigationTitle(L10n.tr("Settings"))
    .modifier(SettingsNavTitleDisplayModifier(isSheet: isSheet))
    .fileImporter(isPresented: $showFolderImporter, allowedContentTypes: [.folder]) { result in
      guard case .success(let url) = result else { return }
      let target = relocatingRootID
      relocatingRootID = nil
      Task {
        do {
          if let target {
            try await library.relocateRoot(target, to: url)
          } else {
            try await library.addRoot(url: url)
          }
        } catch {
          folderImportError = error.localizedDescription
        }
      }
    }
    .alert(
      L10n.tr("Couldn’t Add Folder"),
      isPresented: Binding(
        get: { folderImportError != nil }, set: { if !$0 { folderImportError = nil } })
    ) {
      Button(L10n.tr("OK"), role: .cancel) {}
    } message: {
      Text(folderImportError ?? "")
    }
  }

  // MARK: - Sections

  private var playbackSectionCard: some View {
    let displayedCrossfade = draftCrossfadeDuration ?? player.crossfadeDuration

    return settingsCard(title: L10n.tr("Playback")) {
      Toggle(
        L10n.tr("Prevent System Sleep While Playing"),
        isOn: $preventSystemSleepDuringPlayback
      )

      AppDivider(preset: .section())

      Toggle(
        L10n.tr("Crossfade Songs"),
        isOn: Binding(
          get: { player.crossfadeEnabled },
          set: { enabled in
            player.crossfadeEnabled = enabled
            if !enabled {
              draftCrossfadeDuration = nil
            }
          }
        )
      )

      if player.crossfadeEnabled {
        VStack(alignment: .leading, spacing: 6) {
          Slider(
            value: Binding(
              get: { displayedCrossfade },
              set: { newValue in
                let snapped = newValue.rounded()
                draftCrossfadeDuration = snapped
                if !isEditingCrossfadeDuration {
                  player.crossfadeDuration = snapped
                  draftCrossfadeDuration = nil
                }
              }
            ),
            in: PlayerController.crossfadeRange,
            step: 1,
            onEditingChanged: { editing in
              isEditingCrossfadeDuration = editing
              if !editing, let pending = draftCrossfadeDuration {
                player.crossfadeDuration = pending.rounded()
                draftCrossfadeDuration = nil
              }
            }
          )

          HStack {
            Text("1")
            Spacer()
            Text(L10n.tr("%@ seconds", String(Int(displayedCrossfade.rounded()))))
            Spacer()
            Text("12")
          }
          .font(.caption)
          .monospacedDigit()
          .foregroundStyle(.secondary)
        }
      }

      AppDivider(preset: .section())

      HStack {
        Text(L10n.tr("Now Playing Transition"))
          .font(.subheadline.weight(.medium))
        Spacer()
        Picker(
          L10n.tr("Now Playing Transition"),
          selection: Binding(
            get: { NowPlayingTransitionStyle(rawValue: nowPlayingTransitionRaw) ?? .crossfade },
            set: { nowPlayingTransitionRaw = $0.rawValue }
          )
        ) {
          ForEach(NowPlayingTransitionStyle.allCases) { style in
            Text(style.title).tag(style)
          }
        }
        .labelsHidden()
        .pickerStyle(.menu)
      }
    }
  }

  private var lyricsSectionCard: some View {
    @Bindable var navigation = navigation
    return settingsCard(title: L10n.tr("Lyrics")) {
      Button {
        navigation.isLyricsSourcesPresented = true
      } label: {
        HStack {
          Label(L10n.tr("Lyrics Sources"), systemImage: "quote.bubble")
          Spacer()
          Image(systemName: "chevron.right")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .navigationDestination(isPresented: $navigation.isLyricsSourcesPresented) {
        LyricsSettingsView(
          preferences: lyricsPreferences,
          extensions: []
        )
        .environment(\.languageManager, languageManager)
        .environment(\.locale, languageManager.effectiveLocale)
        .applyTheme(themeManager)
      }

      AppDivider(preset: .section())

      VStack(alignment: .leading, spacing: 6) {
        Text(L10n.tr("Lyrics Animation"))
          .font(.subheadline.weight(.medium))
        Picker(L10n.tr("Lyrics Animation"), selection: lyricsAnimationBinding) {
          ForEach(LyricsAnimationStyle.allCases) { style in
            Text(style.title).tag(style)
          }
        }
        .labelsHidden()
        .pickerStyle(.menu)
      }

      VStack(alignment: .leading, spacing: 6) {
        Text(L10n.tr("Syllable Animation"))
          .font(.subheadline.weight(.medium))
        Picker(L10n.tr("Syllable Animation"), selection: syllableAnimationBinding) {
          ForEach(SyllableAnimationStyle.allCases) { style in
            Text(style.title).tag(style)
          }
        }
        .labelsHidden()
        .pickerStyle(.menu)
      }

      Toggle(
        L10n.tr("Only Show Current Line Translation"),
        isOn: onlyCurrentLineTranslationBinding
      )

      Toggle(
        L10n.tr("Dim Non-Highlighted Lines"),
        isOn: dimNonHighlightedLinesBinding
      )

      if let controller = desktopLyricsController {
        AppDivider(preset: .section())
        desktopLyricsContent(controller: controller)
      }
    }
  }

  @ViewBuilder
  private func desktopLyricsContent(controller: DesktopLyricsWindowController) -> some View {
    @Bindable var settings = controller.settings
    let maxWidth = max(
      DesktopLyricsSettings.minWidth + 100,
      DesktopLyricsSettings.maxAllowedWidth(for: NSScreen.main)
    )
    let displayedFontSize =
      draftFontSize ?? Double(DesktopLyricsSettings.sanitizeFontSize(settings.fontSize))
    let displayedWidth =
      draftPanelWidth ?? Double(DesktopLyricsSettings.clampWidth(settings.panelWidth))

    Text(L10n.tr("Desktop Lyrics"))
      .font(.subheadline.weight(.semibold))
      .foregroundStyle(.secondary)

    Toggle(
      L10n.tr("Show Desktop Lyrics"),
      isOn: Binding(
        get: { settings.isVisible },
        set: { visible in
          desktopLyricsToggleHandler?(visible)
        }
      )
    )

    Toggle(
      L10n.tr("Lock Mouse Click-Through"),
      isOn: Binding(
        get: { settings.isLocked },
        set: { locked in
          controller.setLocked(locked)
        }
      )
    )

    Toggle(
      L10n.tr("Show Next Line / Translation"),
      isOn: $settings.showTranslation
    )

    VStack(alignment: .leading, spacing: 6) {
      Text(L10n.tr("Alignment"))
        .font(.subheadline.weight(.medium))
      Picker(L10n.tr("Alignment"), selection: $settings.alignment) {
        ForEach(DesktopLyricsAlignment.allCases) { align in
          Text(align.title).tag(align)
        }
      }
      .labelsHidden()
      .pickerStyle(.segmented)
    }

    VStack(alignment: .leading, spacing: 6) {
      Text(L10n.tr("Animation"))
        .font(.subheadline.weight(.medium))
      Picker(L10n.tr("Animation"), selection: $settings.animation) {
        ForEach(DesktopLyricsAnimation.allCases) { anim in
          Text(anim.title).tag(anim)
        }
      }
      .labelsHidden()
      .pickerStyle(.menu)
    }

    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Text(L10n.tr("Font Size"))
          .font(.subheadline.weight(.medium))
        Spacer()
        Text("\(Int(displayedFontSize.rounded())) pt")
          .font(.caption)
          .foregroundStyle(.secondary)
      }
      Slider(
        value: Binding(
          get: { displayedFontSize },
          set: { newValue in
            let clamped = Double(DesktopLyricsSettings.sanitizeFontSize(CGFloat(newValue)))
            draftFontSize = clamped
            if !isEditingFontSize {
              settings.fontSize = CGFloat(clamped)
              draftFontSize = nil
            }
          }
        ),
        in: 16...54,
        step: 1,
        onEditingChanged: { editing in
          isEditingFontSize = editing
          if !editing, let pending = draftFontSize {
            settings.fontSize = CGFloat(DesktopLyricsSettings.sanitizeFontSize(CGFloat(pending)))
            draftFontSize = nil
          }
        }
      )
    }

    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Text(L10n.tr("Width"))
          .font(.subheadline.weight(.medium))
        Spacer()
        Text("\(Int(displayedWidth.rounded())) pt")
          .font(.caption)
          .foregroundStyle(.secondary)
      }
      Slider(
        value: Binding(
          get: {
            min(max(displayedWidth, Double(DesktopLyricsSettings.minWidth)), Double(maxWidth))
          },
          set: { newValue in
            let clamped = Double(DesktopLyricsSettings.clampWidth(CGFloat(newValue)))
            draftPanelWidth = clamped
            if !isEditingPanelWidth {
              controller.setWidth(CGFloat(clamped))
              draftPanelWidth = nil
            }
          }
        ),
        in: Double(DesktopLyricsSettings.minWidth)...Double(maxWidth),
        step: 20,
        onEditingChanged: { editing in
          isEditingPanelWidth = editing
          if !editing, let pending = draftPanelWidth {
            controller.setWidth(CGFloat(DesktopLyricsSettings.clampWidth(CGFloat(pending))))
            draftPanelWidth = nil
          }
        }
      )
    }

    HStack {
      Spacer()
      Button(L10n.tr("Reset Position")) {
        draftFontSize = nil
        draftPanelWidth = nil
        controller.resetPosition()
      }
      .buttonStyle(.bordered)
      .controlSize(.small)
    }
  }

  private var appearanceSectionCard: some View {
    settingsCard(title: L10n.tr("Appearance")) {
      VStack(alignment: .leading, spacing: 10) {
        Text(L10n.tr("Accent"))
          .font(.subheadline.weight(.medium))
        foregroundPresetRow
      }

    }
  }

  private func presentSystemColorPanel(initialHex: String) {
    SystemColorPanelCoordinator.shared.present(initialHex: initialHex) { newHex in
      themeManager.setCustomAccentHex(newHex)
    }
  }

  private var foregroundPresetRow: some View {
    HStack(spacing: 0) {
      ForEach(ForegroundColorPreset.allCases) { preset in
        let isSelected = themeManager.settings.foregroundPreset == preset
        let swatchColor = swatchBaseColor(for: preset)

        Button {
          if preset == .custom {
            let initialHex =
              themeManager.settings.customAccentHex ?? AppearanceSettings.defaultAccentHex
            themeManager.setCustomAccentHex(initialHex)
            presentSystemColorPanel(initialHex: initialHex)
          } else {
            themeManager.setForegroundPreset(preset)
          }
        } label: {
          VStack(spacing: 6) {
            ZStack {
              Circle()
                .strokeBorder(
                  isSelected ? swatchColor.opacity(0.85) : Color.clear,
                  lineWidth: 1.75
                )
                .frame(width: 32, height: 32)

              foregroundSwatchFill(for: preset)
                .frame(width: 26, height: 26)
                .clipShape(Circle())

              if isSelected {
                Image(systemName: "checkmark")
                  .font(.system(size: 10.5, weight: .bold))
                  .foregroundStyle(.white)
              } else if preset == .custom {
                Image(systemName: "eyedropper")
                  .font(.system(size: 10, weight: .semibold))
                  .foregroundStyle(.white)
              }
            }
            .animation(.snappy(duration: 0.18), value: isSelected)

            Text(preset.displayName)
              .font(.caption2.weight(isSelected ? .semibold : .regular))
              .foregroundStyle(isSelected ? Color.primary : Color.secondary)
              .lineLimit(1)
          }
          .frame(maxWidth: .infinity)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      }
    }
    .padding(.vertical, 2)
  }

  private func swatchBaseColor(for preset: ForegroundColorPreset) -> Color {
    if preset == .custom, let hex = themeManager.settings.customAccentHex, let c = Color(hex: hex) {
      return c
    }
    return Color(hex: preset.accentHex ?? AppearanceSettings.defaultAccentHex)
      ?? Color(hex: AppearanceSettings.defaultAccentHex)!
  }

  private var librarySectionCard: some View {
    VStack(alignment: .leading, spacing: 8) {
      settingsCard(title: L10n.tr("Library")) {
        Button {
          Task { await library.rescan() }
        } label: {
          HStack {
            Label(L10n.tr("Rescan Library"), systemImage: "arrow.clockwise")
            Spacer()
            if library.isScanning {
              ProgressView()
                .controlSize(.small)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(library.isScanning)

        if library.isScanning {
          HStack(spacing: 10) {
            ProgressView()
              .controlSize(.small)
            Text(
              library.scanProgress.total > 0
                ? L10n.tr(
                  "Reading %@ of %@ songs…", String(library.scanProgress.done),
                  String(library.scanProgress.total))
                : L10n.tr("Looking for music…")
            )
            .font(.caption)
            .foregroundStyle(.secondary)
          }
        }

        AppDivider(preset: .section())

        HStack {
          Text(L10n.tr("Folders"))
            .font(.subheadline.weight(.medium))
          Spacer()
          Button {
            relocatingRootID = nil
            showFolderImporter = true
          } label: {
            Label(L10n.tr("Add Folder"), systemImage: "folder.badge.plus")
              .lineLimit(1)
              .fixedSize(horizontal: true, vertical: false)
          }
          .buttonStyle(.bordered)
          .controlSize(.small)
        }

        foldersListContent
      }
    }
  }

  private var artistSplittingSectionCard: some View {
    VStack(alignment: .leading, spacing: 8) {
      settingsCard(title: L10n.tr("Tag Splitting")) {
        Toggle(L10n.tr("Artist"), isOn: artistSplitEnabledBinding)

        VStack(alignment: .leading, spacing: 6) {
          Text(L10n.tr("Artist Separators"))
            .font(.subheadline.weight(.medium))
          borderlessArtistTextField(
            title: L10n.tr("Artist Separators"),
            text: artistSplitSeparatorsBinding,
            promptText: ArtistSplitSettings.default.separatorsText
          )
          .disabled(!library.artistSplitSettings.isEnabled)
        }

        VStack(alignment: .leading, spacing: 6) {
          Text(L10n.tr("Protected Artists"))
            .font(.subheadline.weight(.medium))
          borderlessArtistTextField(
            title: L10n.tr("Protected Artists"),
            text: artistSplitExcludedArtistsBinding,
            promptText: ArtistSplitSettings.default.excludedArtistsText
          )
          .disabled(!library.artistSplitSettings.isEnabled)
        }

        AppDivider(preset: .section())

        Toggle(L10n.tr("Genre"), isOn: genreSplitEnabledBinding)

        VStack(alignment: .leading, spacing: 6) {
          Text(L10n.tr("Genre Separators"))
            .font(.subheadline.weight(.medium))
          borderlessArtistTextField(
            title: L10n.tr("Genre Separators"),
            text: genreSplitSeparatorsBinding,
            promptText: GenreSplitSettings.default.separatorsText
          )
          .disabled(!library.genreSplitSettings.isEnabled)
        }

        VStack(alignment: .leading, spacing: 6) {
          Text(L10n.tr("Protected Genres"))
            .font(.subheadline.weight(.medium))
          borderlessArtistTextField(
            title: L10n.tr("Protected Genres"),
            text: genreSplitExcludedGenresBinding,
            promptText: GenreSplitSettings.default.excludedGenresText
          )
          .disabled(!library.genreSplitSettings.isEnabled)
        }

        HStack {
          Spacer()
          Button(L10n.tr("Reset to Default Separators")) {
            library.resetArtistSplitSettings()
            library.resetGenreSplitSettings()
            library.setArtistSplitEnabled(false)
            library.setGenreSplitEnabled(false)
          }
          .buttonStyle(.bordered)
          .controlSize(.small)
          .disabled(
            library.artistSplitSettings == .default
              && library.genreSplitSettings == .default
          )
        }
      }

      Text(
        L10n.tr(
          "Separate multiple entries with commas. Leave empty or turn off to keep the original value."
        )
      )
      .font(.caption)
      .foregroundStyle(.secondary)
      .padding(.horizontal, 4)
    }
  }

  private func borderlessArtistTextField(
    title: String,
    text: Binding<String>,
    promptText: String
  ) -> some View {
    TextField(title, text: text, prompt: Text(promptText))
      .textFieldStyle(.plain)
      .padding(.horizontal, 10)
      .padding(.vertical, 7)
      .background(
        Color.primary.opacity(0.08),
        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
      )
  }

  @ViewBuilder
  private var foldersListContent: some View {
    if library.roots.isEmpty && !library.appFolderRemoved {
      Text(L10n.tr("No folders added yet."))
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
    } else {
      ForEach(Array(library.roots.enumerated()), id: \.element.id) { index, root in
        if index > 0 {
          AppDivider(preset: .row(leadingIndent: 36))
        }
        rootRow(root)
      }
      if library.appFolderRemoved {
        if !library.roots.isEmpty {
          AppDivider(preset: .row(leadingIndent: 36))
        }
        Button {
          Task { await library.restoreAppFolder() }
        } label: {
          Label(L10n.tr("Add Music Folder Back"), systemImage: "music.note.house")
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, 2)
      }
    }
  }

  @ViewBuilder
  private func rootRow(_ root: LibraryRoot) -> some View {
    let available = library.isAvailable(root)
    let count = library.tracks.lazy.filter { $0.rootID == root.id }.count
    let removable = library.isRemovable(root)
    let rootDisplayName = L10n.displayRootName(root)

    HStack(spacing: 12) {
      Image(systemName: root.kind == .appFolder ? "music.note.house" : "folder.fill")
        .foregroundStyle(.primary)
        .frame(width: 24)
      VStack(alignment: .leading, spacing: 2) {
        Text(rootDisplayName)
          .lineLimit(1)
        Text(
          available ? L10n.songCount(count) : L10n.tr("Unavailable — folder moved or disconnected")
        )
        .font(.caption)
        .foregroundStyle(available ? Color.secondary : Color.orange)
      }
      Spacer()

      if removable {
        Button(L10n.tr("Remove Folder"), systemImage: "minus.circle") {
          confirmRemoveRoot(root)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .help(L10n.tr("Remove Folder"))
        .accessibilityLabel(L10n.tr("Remove Folder"))
      }
    }
    .contextMenu {
      let folderIDs = library.orderedTracks(under: root.id, path: "").map(\.id)
      if !folderIDs.isEmpty {
        Button(L10n.tr("Play Folder"), systemImage: "play.fill") {
          player.playInNamedQueue(folderIDs, name: root.name)
        }
      }
      if root.kind == .picked {
        Button(L10n.tr("Locate Again…"), systemImage: "folder.badge.questionmark") {
          relocatingRootID = root.id
          showFolderImporter = true
        }
      }
      if !root.normalizedExcludedPaths.isEmpty {
        Button(
          L10n.tr("Restore Removed Subfolders (%@)", String(root.normalizedExcludedPaths.count)),
          systemImage: "arrow.uturn.backward"
        ) {
          Task { await library.restoreExcludedFolders(root.id) }
        }
      }
      if removable {
        Button(L10n.tr("Remove Folder"), systemImage: "trash", role: .destructive) {
          confirmRemoveRoot(root)
        }
      }
      TrackMenuItems(ids: library.tracks(under: root.id, path: "").map(\.id))
    }
  }

  private func confirmRemoveRoot(_ root: LibraryRoot) {
    let songCount = library.tracks.lazy.filter { $0.rootID == root.id }.count
    deletePrompt.confirmFolder(
      rootID: root.id,
      path: "",
      name: L10n.displayRootName(root),
      songCount: songCount,
      isCloud: false,
      isAppFolderRoot: root.kind == .appFolder,
      library: library,
      lyricsStore: lyricsStore
    )
  }

  private var aboutSectionCard: some View {
    settingsCard(title: L10n.tr("Updates")) {
      Button {
        updateManager.presentManualCheck()
      } label: {
        HStack {
          Label(L10n.tr("Check for Updates"), systemImage: "arrow.down.circle")
          Spacer()
          if updateManager.hasAvailableUpdate {
            Circle()
              .fill(themeManager.accentColor)
              .frame(width: 8, height: 8)
              .accessibilityLabel(L10n.tr("Update available"))
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
    }
  }

  @ViewBuilder
  private func settingsCard<Content: View>(title: String, @ViewBuilder content: () -> Content)
    -> some View
  {
    VStack(alignment: .leading, spacing: 8) {
      Text(title)
        .font(.headline)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)

      VStack(alignment: .leading, spacing: 14) {
        content()
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(16)
      .background(
        AppCardBackground(
          themeManager: themeManager,
          colorScheme: colorScheme
        )
      )
    }
  }

  // MARK: - Helpers

  private var lyricsAnimationBinding: Binding<LyricsAnimationStyle> {
    Binding(
      get: { themeManager.settings.lyricsAnimationStyle },
      set: { themeManager.setLyricsAnimationStyle($0) }
    )
  }

  private var syllableAnimationBinding: Binding<SyllableAnimationStyle> {
    Binding(
      get: { SyllableAnimationStyle(rawValue: syllableAnimationRaw) ?? .standard },
      set: { newValue in
        syllableAnimationRaw = newValue.rawValue
        UserDefaults.standard.set(newValue.rawValue, forKey: SyllableAnimationStyle.storageKey)
        NotificationCenter.default.post(
          name: .timbreSyllableAnimationStyleDidChange,
          object: newValue.rawValue
        )
      }
    )
  }

  private var onlyCurrentLineTranslationBinding: Binding<Bool> {
    Binding(
      get: { onlyCurrentLineTranslation },
      set: { onlyCurrentLineTranslation = $0 }
    )
  }

  private var dimNonHighlightedLinesBinding: Binding<Bool> {
    Binding(
      get: { dimNonHighlightedLines },
      set: { dimNonHighlightedLines = $0 }
    )
  }

  private var artistSplitEnabledBinding: Binding<Bool> {
    Binding(
      get: { library.artistSplitSettings.isEnabled },
      set: { library.setArtistSplitEnabled($0) }
    )
  }

  private var artistSplitSeparatorsBinding: Binding<String> {
    Binding(
      get: { library.artistSplitSettings.separatorsText },
      set: { library.setArtistSplitSeparatorsText($0) }
    )
  }

  private var artistSplitExcludedArtistsBinding: Binding<String> {
    Binding(
      get: { library.artistSplitSettings.excludedArtistsText },
      set: { library.setArtistSplitExcludedArtistsText($0) }
    )
  }

  private var genreSplitEnabledBinding: Binding<Bool> {
    Binding(
      get: { library.genreSplitSettings.isEnabled },
      set: { library.setGenreSplitEnabled($0) }
    )
  }

  private var genreSplitSeparatorsBinding: Binding<String> {
    Binding(
      get: { library.genreSplitSettings.separatorsText },
      set: { library.setGenreSplitSeparatorsText($0) }
    )
  }

  private var genreSplitExcludedGenresBinding: Binding<String> {
    Binding(
      get: { library.genreSplitSettings.excludedGenresText },
      set: { library.setGenreSplitExcludedGenresText($0) }
    )
  }

  @ViewBuilder
  private func foregroundSwatchFill(for preset: ForegroundColorPreset) -> some View {
    switch preset {
    case .custom:
      if let hex = themeManager.settings.customAccentHex, let color = Color(hex: hex) {
        color
      } else {
        AngularGradient(
          colors: [.red, .orange, .yellow, .green, .blue, .purple, .red],
          center: .center
        )
      }
    default:
      Color(hex: preset.accentHex ?? AppearanceSettings.defaultAccentHex)!
    }
  }
}

private struct SettingsBottomFadeMask: View {
  var height: CGFloat = 96

  @Environment(\.colorScheme) private var colorScheme

  private var bottomFadeColor: Color {
    colorScheme == .dark
      ? Color(nsColor: .windowBackgroundColor)
      : Color(nsColor: .windowBackgroundColor)
  }

  var body: some View {
    LinearGradient(
      stops: [
        .init(color: .clear, location: 0.0),
        .init(color: bottomFadeColor.opacity(0.45), location: 0.55),
        .init(color: bottomFadeColor.opacity(0.88), location: 1.0),
      ],
      startPoint: .top,
      endPoint: .bottom
    )
    .frame(height: height)
    .frame(maxWidth: .infinity, alignment: .bottom)
    .ignoresSafeArea(.all, edges: .bottom)
  }
}

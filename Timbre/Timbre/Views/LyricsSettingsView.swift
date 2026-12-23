import SwiftUI

struct LyricsSettingsView: View {
  @Bindable var preferences: LyricsPreferencesStore
  let extensions: [CloudLyricsExtensionDescriptor]
  @State private var draggingID: String?
  @State private var targetID: String?

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        Text(L10n.tr("Lyrics Sources"))
          .font(.title2.bold())

        VStack(alignment: .leading, spacing: 8) {
          Toggle(
            L10n.tr("Prefer Syllable-Synced Lyrics"),
            isOn: $preferences.preferSyllableSynced
          )

          Toggle(
            L10n.tr("Auto-Search Online Lyrics"),
            isOn: $preferences.autoSearchLyrics
          )

          if preferences.autoSearchLyrics {
            Text(
              L10n.tr(
                "Ignores whether Local Files is enabled below and searches online automatically."
              )
            )
            .font(.caption)
            .foregroundStyle(.secondary)
          }
        }
        .padding(.vertical, 6)

        Divider()

        HStack(alignment: .top, spacing: 16) {
          Text(L10n.tr("Priority"))
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.secondary)
            .frame(width: 64, alignment: .leading)
            .padding(.top, 12)

          VStack(spacing: 8) {
            ForEach(Array(preferences.sources.enumerated()), id: \.element.id) { index, item in
              sourceCard(index: index, item: item)
            }
          }
        }
      }
      .padding(24)
    }
    .navigationTitle(L10n.tr("Lyrics"))
    .onAppear {
      preferences.syncExtensions(extensions)
    }
  }

  private func sourceCard(index: Int, item: LyricsSourcePriorityItem) -> some View {
    let isDragging = draggingID == item.id
    let isTarget = targetID == item.id && draggingID != item.id

    return HStack(spacing: 12) {
      Image(systemName: "line.3.horizontal")
        .foregroundStyle(.secondary)
        .frame(width: 16)

      Text("\(index + 1)")
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .frame(width: 18, alignment: .trailing)

      Text(displayName(for: item.kind))
        .frame(maxWidth: .infinity, alignment: .leading)

      Toggle(
        "",
        isOn: Binding(
          get: { preferences.sources[index].isEnabled },
          set: { preferences.sources[index].isEnabled = $0 }
        )
      )
      .labelsHidden()
    }
    .padding(.vertical, 12)
    .padding(.horizontal, 14)
    .background(
      RoundedRectangle(cornerRadius: 10)
        .fill(isDragging ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.08))
    )
    .overlay(
      RoundedRectangle(cornerRadius: 10)
        .stroke(
          isTarget ? Color.accentColor : Color.secondary.opacity(0.16),
          lineWidth: isTarget ? 1.5 : 1
        )
    )
    .scaleEffect(isDragging ? 1.02 : 1)
    .contentShape(RoundedRectangle(cornerRadius: 10))
    .draggable(item.id) {
      sourceDragPreview(index: index, item: item)
        .onAppear { draggingID = item.id }
    }
    .dropDestination(for: String.self) { droppedIDs, _ in
      defer {
        draggingID = nil
        targetID = nil
      }
      guard let movedID = droppedIDs.first ?? draggingID else { return false }
      return moveSource(id: movedID, toTargetID: item.id)
    } isTargeted: { targeted in
      targetID = targeted ? item.id : (targetID == item.id ? nil : targetID)
    }
  }

  private func sourceDragPreview(index: Int, item: LyricsSourcePriorityItem) -> some View {
    HStack(spacing: 12) {
      Image(systemName: "line.3.horizontal")
        .foregroundStyle(.secondary)
      Text("\(index + 1)")
        .monospacedDigit()
        .foregroundStyle(.secondary)
      Text(displayName(for: item.kind))
    }
    .padding(.vertical, 10)
    .padding(.horizontal, 14)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
  }

  private func moveSource(id: String, toTargetID: String) -> Bool {
    guard id != toTargetID,
      let fromIndex = preferences.sources.firstIndex(where: { $0.id == id }),
      let toIndex = preferences.sources.firstIndex(where: { $0.id == toTargetID })
    else { return false }

    withAnimation(.snappy(duration: 0.2)) {
      preferences.sources.move(
        fromOffsets: IndexSet(integer: fromIndex),
        toOffset: toIndex > fromIndex ? toIndex + 1 : toIndex
      )
    }
    return true
  }

  private func displayName(for kind: LyricsSourceKind) -> String {
    switch kind {
    case .localFile: L10n.tr("Local Files")
    case .netease: L10n.tr("NetEase")
    case .kugou: L10n.tr("Kugou")
    case .qqmusic: L10n.tr("QQMusic")
    case .lrclib: "LRCLIB"
    case .ext(let id): extensions.first(where: { $0.id == id })?.name ?? id
    }
  }
}

import SwiftUI

struct ToastOverlayView: View {
  var bottomPadding: CGFloat = 18
  var useWhiteText: Bool = false

  @Environment(\.toastManager) private var toastManager
  @Environment(\.themeManager) private var themeManager
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var accentTint: Color {
    useWhiteText ? Color.white : themeManager.accentColor
  }

  private var messageColor: Color {
    useWhiteText ? Color.white : Color.primary
  }

  var body: some View {
    ZStack(alignment: .bottom) {
      if let toast = toastManager.currentToast {
        let toastShape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        HStack(spacing: 10) {
          if let systemImage = toast.systemImage {
            Image(systemName: systemImage)
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(accentTint)
          }
          Text(toast.message)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(messageColor)
            .lineLimit(2)

          if toast.undoAction != nil {
            Button {
              toastManager.performUndo()
            } label: {
              Text(toast.undoTitle ?? L10n.tr("Undo"))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(accentTint)
            .buttonStyle(.borderless)
            .layoutPriority(1)
            .padding(.leading, 4)
          }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background {
          if #available(macOS 26.0, *) {
            Color.clear
              .glassEffect(.regular.interactive(), in: toastShape)
          } else {
            toastShape
              .fill(.regularMaterial)
          }
        }
        .shadow(color: .black.opacity(0.16), radius: 12, y: 4)
        .padding(.horizontal, 16)
        .padding(.bottom, bottomPadding)
        .contentShape(toastShape)
        .onTapGesture {
          toastManager.dismiss()
        }
        .transition(TimbreMotion.overlayBottomTransition(reduceMotion: reduceMotion))
        .id(toast.id)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    .allowsHitTesting(toastManager.currentToast != nil)
    .animation(
      TimbreMotion.panelToggle(reduceMotion: reduceMotion), value: toastManager.currentToast?.id
    )
    .accessibilityElement(children: .contain)
  }
}

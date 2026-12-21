import SwiftUI

enum AppDividerPreset {
  case section(leadingIndent: CGFloat = 0)
  case row(leadingIndent: CGFloat = 36)
}

struct AppDivider: View {
  var leadingIndent: CGFloat = 0
  var trailingIndent: CGFloat = 0
  var opacity: Double = 0.14
  var thickness: CGFloat? = nil

  @Environment(\.displayScale) private var displayScale
  @Environment(\.themeManager) private var themeManager

  init(
    leadingIndent: CGFloat = 0,
    trailingIndent: CGFloat = 0,
    opacity: Double = 0.14,
    thickness: CGFloat? = nil
  ) {
    self.leadingIndent = leadingIndent
    self.trailingIndent = trailingIndent
    self.opacity = opacity
    self.thickness = thickness
  }

  init(preset: AppDividerPreset, opacity: Double? = nil, thickness: CGFloat? = nil) {
    switch preset {
    case .section(let indent):
      self.leadingIndent = indent
      self.trailingIndent = 0
      self.opacity = opacity ?? 0.14
      self.thickness = thickness
    case .row(let indent):
      self.leadingIndent = indent
      self.trailingIndent = 0
      self.opacity = opacity ?? 0.12
      self.thickness = thickness
    }
  }

  private var baseColor: Color {
    themeManager.primaryForegroundColor ?? Color.primary
  }

  private var effectiveOpacity: Double {
    if themeManager.hasBackgroundImage {
      return min(1.0, opacity * 1.25)
    }
    return opacity
  }

  var body: some View {
    let resolvedHeight = thickness ?? 1
    Rectangle()
      .fill(baseColor.opacity(0.06))
      .frame(height: resolvedHeight)
      .padding(.leading, leadingIndent)
      .padding(.trailing, trailingIndent)
      .frame(maxWidth: .infinity)
  }
}

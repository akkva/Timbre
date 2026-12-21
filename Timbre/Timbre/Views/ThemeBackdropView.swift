import AppKit
import SwiftUI

struct ThemeBackdropView: View {
  enum Role {
    case mainContent
    case sidebar
    case playerBar
  }

  var role: Role = .mainContent

  @Environment(\.themeManager) private var themeManager
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    switch role {
    case .mainContent:
      mainContentBackdrop
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    case .sidebar:
      sidebarBackdrop
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    case .playerBar:
      playerBarBackdrop
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
  }

  @ViewBuilder
  private var mainContentBackdrop: some View {
    if let customColor = themeManager.activeBackgroundColor {
      customColor
    } else {
      Color.clear
    }
  }

  @ViewBuilder
  private var sidebarBackdrop: some View {
    if let sidebarColor = themeManager.activeSidebarBackgroundColor {
      sidebarColor
    } else if let mainColor = themeManager.activeBackgroundColor {
      mainColor
    } else {
      Color.clear
    }
  }

  @ViewBuilder
  private var playerBarBackdrop: some View {
    if let customColor = themeManager.activeBackgroundColor {
      customColor
    } else {
      Color.clear
    }
  }

  private var defaultPlayerBarBaseColor: Color {
    let scheme = themeManager.preferredColorScheme ?? colorScheme
    return scheme == .dark
      ? Color(red: 0.12, green: 0.12, blue: 0.13) : Color(red: 0.98, green: 0.98, blue: 0.98)
  }
}

struct ThemeStylingModifier: ViewModifier {
  let themeManager: ThemeManager

  func body(content: Content) -> some View {
    let styled =
      content
      .environment(\.themeManager, themeManager)
      .preferredColorScheme(themeManager.preferredColorScheme)

    if let fg = themeManager.primaryForegroundColor {
      styled.foregroundStyle(fg, fg.opacity(0.68))
    } else {
      styled
    }
  }
}

extension View {
  func applyTheme(_ themeManager: ThemeManager) -> some View {
    modifier(ThemeStylingModifier(themeManager: themeManager))
  }

  @ViewBuilder
  func hiddenScrollBackgroundIfThemed(_ themeManager: ThemeManager) -> some View {
    if themeManager.hasCustomBackdrop {
      scrollContentBackground(.hidden)
    } else {
      self
    }
  }
}

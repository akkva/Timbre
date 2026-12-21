import SwiftUI

enum AppLayout: Equatable {
  case sidebar, compact

  static let minimumSidebarWidth: CGFloat = 700
  static let minimumWideHeroWidth: CGFloat = 520

  static func resolve(width: CGFloat) -> AppLayout {
    width.isFinite && width >= minimumSidebarWidth ? .sidebar : .compact
  }

  static func usesInWindowPlayer(for layout: AppLayout) -> Bool {
    true
  }

  static func usesWideDetailHero(forWidth width: CGFloat) -> Bool {
    guard width.isFinite && width > 0 else { return true }
    return width >= minimumWideHeroWidth
  }
}

enum SidePanel: String {
  case queue, lyrics
}

struct StableCardGridLayout: Equatable {
  let cardWidth: CGFloat
  let horizontalSpacing: CGFloat
  let compactMinimumWidth: CGFloat

  static let playlists = StableCardGridLayout(
    cardWidth: 176, horizontalSpacing: 18, compactMinimumWidth: 156)
  static let albums = StableCardGridLayout(
    cardWidth: 168, horizontalSpacing: 16, compactMinimumWidth: 150)
  static let artists = StableCardGridLayout(
    cardWidth: 152, horizontalSpacing: 16, compactMinimumWidth: 136)

  static func usesFixedCardSize(availableWidth: CGFloat, compactMinimumWidth: CGFloat) -> Bool {
    guard availableWidth.isFinite && availableWidth > 0 else { return true }
    return availableWidth >= compactMinimumWidth
  }

  static func availableContentWidth(containerWidth: CGFloat, horizontalPadding: CGFloat) -> CGFloat
  {
    guard containerWidth.isFinite else { return 0 }
    let padding = horizontalPadding.isFinite ? max(0, horizontalPadding) : 0
    return max(0, containerWidth - padding * 2)
  }

  func shouldAnimateColumnReflow(
    previousAvailableWidth: CGFloat,
    newAvailableWidth: CGFloat,
    usesFixedSize: Bool
  ) -> Bool {
    guard usesFixedSize,
      previousAvailableWidth.isFinite, previousAvailableWidth > 0,
      newAvailableWidth.isFinite, newAvailableWidth > 0
    else {
      return false
    }
    return columnCount(forAvailableWidth: previousAvailableWidth)
      != columnCount(forAvailableWidth: newAvailableWidth)
      && resolvedCardWidth(forAvailableWidth: previousAvailableWidth)
        == resolvedCardWidth(forAvailableWidth: newAvailableWidth)
  }

  func columnCount(forAvailableWidth availableWidth: CGFloat) -> Int {
    guard availableWidth.isFinite, availableWidth > 0 else { return 1 }
    return max(
      1, Int(floor((availableWidth + horizontalSpacing) / (cardWidth + horizontalSpacing))))
  }

  func resolvedCardWidth(forAvailableWidth availableWidth: CGFloat) -> CGFloat {
    guard availableWidth.isFinite, availableWidth > 0 else { return cardWidth }
    return min(cardWidth, availableWidth)
  }

  func resolvedGridWidth(forAvailableWidth availableWidth: CGFloat) -> CGFloat? {
    guard availableWidth.isFinite, availableWidth > 0 else { return nil }
    let count = columnCount(forAvailableWidth: availableWidth)
    let width = resolvedCardWidth(forAvailableWidth: availableWidth)
    let total = CGFloat(count) * width + CGFloat(max(0, count - 1)) * horizontalSpacing
    return min(availableWidth, total)
  }

  func columns(forAvailableWidth availableWidth: CGFloat, usesFixedSize: Bool) -> [GridItem] {
    guard usesFixedSize else {
      return [GridItem(.adaptive(minimum: compactMinimumWidth), spacing: horizontalSpacing)]
    }
    guard availableWidth > 0 else {
      return [
        GridItem(
          .adaptive(minimum: compactMinimumWidth, maximum: cardWidth), spacing: horizontalSpacing)
      ]
    }
    let width = resolvedCardWidth(forAvailableWidth: availableWidth)
    return Array(
      repeating: GridItem(
        .flexible(minimum: 0, maximum: width), spacing: horizontalSpacing, alignment: .top),
      count: columnCount(forAvailableWidth: availableWidth)
    )
  }
}

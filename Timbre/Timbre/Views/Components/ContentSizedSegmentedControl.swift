import AppKit
import SwiftUI

enum ContentSizedSegmentedControlLayout {
  static let defaultHorizontalPadding: CGFloat = 20
  static let minimumSegmentWidth: CGFloat = 44

  static func segmentWidths(
    forTitles titles: [String],
    font: NSFont = .systemFont(ofSize: 13, weight: .medium),
    availableWidth: CGFloat? = nil,
    horizontalPadding: CGFloat = defaultHorizontalPadding
  ) -> [CGFloat] {
    guard !titles.isEmpty else { return [] }
    let attrs: [NSAttributedString.Key: Any] = [.font: font]
    let ideal = titles.map { title -> CGFloat in
      let textWidth = ceil((title as NSString).size(withAttributes: attrs).width)
      return max(minimumSegmentWidth, textWidth + horizontalPadding)
    }
    let idealTotal = ideal.reduce(0, +)
    guard let availableWidth,
      availableWidth.isFinite,
      availableWidth > 0,
      idealTotal > availableWidth
    else {
      return ideal
    }
    let scale = availableWidth / idealTotal
    return ideal.map { max(28, floor($0 * scale)) }
  }
}

struct ContentSizedSegmentedControl<Item: Hashable & Identifiable>: NSViewRepresentable {
  let items: [Item]
  let selection: Binding<Item>
  let title: (Item) -> String
  var onSelect: ((Item) -> Void)? = nil

  final class Coordinator: NSObject {
    var parent: ContentSizedSegmentedControl

    init(parent: ContentSizedSegmentedControl) {
      self.parent = parent
    }

    @objc func valueChanged(_ sender: Any?) {
      guard let control = sender as? NSSegmentedControl else { return }
      let idx = control.selectedSegment
      guard idx >= 0, idx < parent.items.count else { return }
      let chosen = parent.items[idx]
      if let onSelect = parent.onSelect {
        onSelect(chosen)
      } else {
        parent.selection.wrappedValue = chosen
      }
    }
  }

  func makeCoordinator() -> Coordinator {
    Coordinator(parent: self)
  }

  func makeNSView(context: Context) -> NSSegmentedControl {
    let titles = items.map(title)
    let control = NSSegmentedControl(
      labels: titles,
      trackingMode: .selectOne,
      target: context.coordinator,
      action: #selector(Coordinator.valueChanged(_:))
    )
    control.segmentStyle = .automatic
    control.segmentDistribution = .fillProportionally
    control.font = Self.measurementFont
    control.setContentHuggingPriority(.required, for: .horizontal)
    control.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
    syncSegments(control)
    return control
  }

  func updateNSView(_ nsView: NSSegmentedControl, context: Context) {
    context.coordinator.parent = self
    nsView.font = Self.measurementFont
    if nsView.segmentStyle != .automatic {
      nsView.segmentStyle = .automatic
    }
    syncSegments(nsView)
  }

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    nsView: NSSegmentedControl,
    context: Context
  ) -> CGSize? {
    syncSegments(nsView)
    let intrinsic = nsView.intrinsicContentSize
    let width: CGFloat
    if intrinsic.width > 0 {
      if let proposedWidth = proposal.width, proposedWidth.isFinite, proposedWidth > 0 {
        width = min(intrinsic.width, proposedWidth)
      } else {
        width = intrinsic.width
      }
    } else {
      let titles = items.map(title)
      width = ContentSizedSegmentedControlLayout.segmentWidths(
        forTitles: titles,
        font: Self.measurementFont,
        availableWidth: proposal.width
      ).reduce(0, +)
    }
    let height = intrinsic.height > 0 ? intrinsic.height : 28
    return CGSize(width: ceil(width), height: ceil(height))
  }

  private static var measurementFont: NSFont {
    .systemFont(ofSize: 13, weight: .semibold)
  }

  private func syncSegments(_ control: NSSegmentedControl) {
    let titles = items.map(title)
    if control.segmentCount != titles.count {
      control.segmentCount = titles.count
    }
    for (index, label) in titles.enumerated() {
      if control.label(forSegment: index) != label {
        control.setLabel(label, forSegment: index)
      }
    }

    let selectedIndex = items.firstIndex(of: selection.wrappedValue) ?? -1
    if control.selectedSegment != selectedIndex {
      control.selectedSegment = selectedIndex
    }
  }
}

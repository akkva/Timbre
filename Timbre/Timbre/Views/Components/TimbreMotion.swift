import SwiftUI

enum TimbreMotion {
  static let peerSlideOffset: CGFloat = 8

  static func viewSwitch(reduceMotion: Bool) -> Animation? {
    reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.92)
  }

  static func panelToggle(reduceMotion: Bool) -> Animation? {
    reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.92)
  }

  static func gridReflow(reduceMotion: Bool) -> Animation? {
    reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.90)
  }

  static func playerPresentation(reduceMotion: Bool) -> Animation? {
    reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.92)
  }

  static func contentChange(reduceMotion: Bool) -> Animation? {
    reduceMotion ? nil : .easeInOut(duration: 0.18)
  }

  static func microInteraction(reduceMotion: Bool) -> Animation? {
    reduceMotion ? nil : .easeOut(duration: 0.12)
  }

  static func hoverState(reduceMotion: Bool) -> Animation? {
    reduceMotion ? nil : .easeOut(duration: 0.14)
  }

  static func symbolToggle(reduceMotion: Bool) -> Animation? {
    reduceMotion ? nil : .spring(response: 0.20, dampingFraction: 0.90)
  }

  static func peerSwitchTransition(forward: Bool, reduceMotion: Bool) -> AnyTransition {
    if reduceMotion {
      return .opacity
    }
    return .asymmetric(
      insertion: .opacity.combined(with: .offset(x: forward ? peerSlideOffset : -peerSlideOffset)),
      removal: .opacity
    )
  }

  static func overlayBottomTransition(reduceMotion: Bool) -> AnyTransition {
    reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity)
  }

  static func overlayTopScaleTransition(reduceMotion: Bool) -> AnyTransition {
    reduceMotion ? .opacity : .scale(scale: 0.98, anchor: .top).combined(with: .opacity)
  }
}

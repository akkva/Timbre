import Foundation
import IOKit.pwr_mgt

@MainActor
final class SleepAssertionController {
  private var assertionID: IOPMAssertionID = IOPMAssertionID(0)
  private var isActive = false

  func sync(shouldPreventSleep: Bool, reason: String = "Timbre Audio Playback") {
    if shouldPreventSleep {
      acquireIfNeeded(reason: reason)
    } else {
      releaseIfNeeded()
    }
  }

  private func acquireIfNeeded(reason: String) {
    guard !isActive else { return }
    var id = IOPMAssertionID(0)
    let result = IOPMAssertionCreateWithName(
      kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
      IOPMAssertionLevel(kIOPMAssertionLevelOn),
      reason as CFString,
      &id
    )
    if result == kIOReturnSuccess {
      assertionID = id
      isActive = true
    }
  }

  func releaseIfNeeded() {
    guard isActive else { return }
    IOPMAssertionRelease(assertionID)
    assertionID = IOPMAssertionID(0)
    isActive = false
  }
}

import AppKit
import ScreenCaptureKit

@MainActor
final class Session: NSObject, ObservableObject, @preconcurrency SCStreamOutput, SCStreamDelegate {
  enum Phase: String {
    case idle = "Ready"
    case starting = "Connecting"
    case equip = "Checking rod"
    case settle = "Equipping rod"
    case cast = "Charging cast"
    case shake = "Waiting for SHAKE"
    case reel = "Reeling"
    case rest = "Resetting"
  }

  @Published private(set) var phase = Phase.idle
  @Published private(set) var message = "Open Fisch and face the water before starting."
  @Published private(set) var rounds = 0
  private var slot = 1
  @Published private(set) var casts = 0
  private(set) var startedAt = Date()
  private var panel: FishingPanel?
  // Normal casts release on the green zone. Bound the hold if the meter disappears.
  private static let maximumCastHold: TimeInterval = 2
  private var stream: SCStream?
  private var target: NSRunningApplication?
  private var bounds = CGRect.zero
  private var watchdog: Task<Void, Never>?
  private var generation = UUID()
  private var began = 0.0
  private var lastFrame = 0.0
  private var lastSeen = 0.0
  private var lastClick = 0.0
  private var shakeDown = false
  private var missedCast = false
  private var retried = false
  private var lastShake: CGPoint?
  private var reelFrames = 0
  private var tracked: Reel?
  private var spaceDown = false
  private var windowID: CGWindowID = 0
  private var checkedBounds = 0.0
  private var held: CGPoint?
  private var steering = Steering()
  private var now: Double { ProcessInfo.processInfo.systemUptime }

  func start(slot: Int) async {
    guard phase == .idle else { return }
    guard AXIsProcessTrusted(), CGPreflightScreenCaptureAccess() else {
      message = "Enable both permissions, then reopen Tsuri."
      return
    }
    guard
      let app = NSRunningApplication.runningApplications(
        withBundleIdentifier: "com.roblox.RobloxPlayer"
      ).first
    else {
      message = "Open Roblox and enter Fisch first."
      return
    }
    self.slot = slot
    let id = UUID()
    generation = id
    rounds = 0
    casts = 0
    startedAt = Date()
    retried = false
    lastShake = nil
    change(.starting)
    target = app
    app.activate()
    do {
      try await Task.sleep(for: .milliseconds(650))
      guard generation == id else { return }
      let content = try await SCShareableContent.excludingDesktopWindows(
        true, onScreenWindowsOnly: true)
      guard generation == id else { return }
      guard app.isActive else {
        stop("Bring Roblox to the foreground and try again.")
        return
      }
      guard
        let window = content.windows.filter({
          $0.owningApplication?.processID == app.processIdentifier && $0.windowLayer == 0
        }).max(by: { $0.frame.width < $1.frame.width }), window.frame.width >= 640,
        window.frame.height >= 400
      else {
        stop("Keep a visible Roblox window at least 640 × 400 points.")
        return
      }
      windowID = window.windowID
      bounds = window.frame
      let filter = SCContentFilter(desktopIndependentWindow: window)
      let config = SCStreamConfiguration()
      config.width = Int(bounds.width)
      config.height = Int(bounds.height)
      config.pixelFormat = kCVPixelFormatType_32BGRA
      config.showsCursor = false
      config.ignoreShadowsSingleWindow = true
      config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
      config.queueDepth = 3
      let capture = SCStream(filter: filter, configuration: config, delegate: self)
      try capture.addStreamOutput(self, type: .screen, sampleHandlerQueue: .main)
      stream = capture
      try await capture.startCapture()
      guard generation == id else { return }
      panel = FishingPanel(session: self)
      panel?.show(in: bounds)
      lastFrame = now
      change(.equip)
      watchdog = Task { [weak self] in
        while !Task.isCancelled {
          self?.check()
          try? await Task.sleep(for: .milliseconds(16))
        }
      }
    } catch {
      if generation == id { stop(error.localizedDescription) }
    }
  }

  private func refreshBounds() -> Bool {
    checkedBounds = now
    guard
      let windows = CGWindowListCopyWindowInfo(.optionIncludingWindow, windowID)
        as? [[String: Any]],
      let info = windows.first, info[kCGWindowIsOnscreen as String] as? Bool == true,
      let dict = info[kCGWindowBounds as String] as? NSDictionary,
      let rect = CGRect(dictionaryRepresentation: dict), rect.size == bounds.size
    else {
      stop("Roblox was hidden or resized. Restore the window and start again.")
      return false
    }
    if rect.origin != bounds.origin {
      bounds = rect
      panel?.position(for: rect)
    }
    return true
  }

  private func check() {
    guard target?.isActive == true else {
      stop("Roblox lost focus.")
      return
    }
    if CGEventSource.keyState(.combinedSessionState, key: 53) {
      stop()
      return
    }
    if now - checkedBounds > 0.2 && !refreshBounds() { return }
    if shakeDown && now - lastClick >= 0.035 { release() }
    if now - lastFrame > 1 {
      stop("No fresh frames from Roblox.")
      return
    }
    if phase == .cast && now - began >= Self.maximumCastHold {
      release()
      missedCast = true
      change(.shake)
      message = "Cast meter missed. Checking for a bite."
    }
    if phase == .shake && missedCast && now - began > 6 {
      guard !retried else {
        stop("No cast meter or bite after two tries. Check the rod and fishing spot.")
        return
      }
      retried = true
      change(.equip)
    }
    if phase == .shake && now - began > 35 { stop("No reel bar detected within 35 seconds.") }
  }

  func stop(_ reason: String = "Stopped.") {
    generation = UUID()
    watchdog?.cancel()
    release()
    panel?.dismiss()
    panel = nil
    target = nil
    phase = .idle
    message = reason
    if let capture = stream {
      stream = nil
      capture.stopCapture { error in
        if let error { NSLog("Capture stop: %@", error.localizedDescription) }
      }
    }
  }

  nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
    let id = ObjectIdentifier(stream)
    Task { @MainActor in
      if self.stream.map(ObjectIdentifier.init) == id { stop(error.localizedDescription) }
    }
  }

  func stream(
    _ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType
  ) {
    guard let buffer = sample.imageBuffer,
      CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess
    else { return }
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    guard let bytes = CVPixelBufferGetBaseAddress(buffer) else { return }
    let frame = Frame(
      pixels: UnsafeRawPointer(bytes).assumingMemoryBound(to: UInt8.self),
      strideBytes: CVPixelBufferGetBytesPerRow(buffer), w: CVPixelBufferGetWidth(buffer),
      h: CVPixelBufferGetHeight(buffer))
    guard self.stream === stream else { return }
    lastFrame = now
    process(frame)
  }

  private func change(_ next: Phase) {
    phase = next
    began = now
    message = "Keep Roblox focused. Press Esc to stop."
  }

  private func process(_ frame: Frame) {
    guard target?.isActive == true else {
      stop("Roblox lost focus.")
      return
    }
    let elapsed = now - began
    switch phase {
    case .idle, .starting: break
    case .equip:
      guard elapsed > 0.16 else { return }
      if frame.selected(slot: slot) {
        cast()
        return
      }
      guard elapsed > 0.45 else { return }
      let keys: [CGKeyCode] = [18, 19, 20, 21, 23, 22, 26, 28, 25]
      guard keys.indices.contains(slot - 1) else {
        stop("Invalid slot.")
        return
      }
      for down in [true, false] {
        CGEvent(keyboardEventSource: nil, virtualKey: keys[slot - 1], keyDown: down)?.post(
          tap: .cghidEventTap)
      }
      change(.settle)
    case .settle:
      if elapsed > 0.55 && frame.selected(slot: slot) {
        cast()
      } else if elapsed > 1.5 {
        stop("Could not confirm the selected rod slot.")
      }
    case .cast:
      if frame.perfectCast() {
        release()
        change(.shake)
      }
    case .shake, .reel:
      if let reel = frame.reel(tracking: tracked) {
        tracked = reel
        if phase != .reel {
          reelFrames += 1
          guard reelFrames >= 2 else { return }
          release()
          steering = Steering()
          change(.reel)
        }
        lastSeen = now
        setSpace(steering.shouldHold(reel, now: lastFrame, holding: spaceDown))
      } else if phase == .reel {
        if now - lastSeen > 0.075 { release() }
        if now - lastSeen > 0.15 { tracked = nil }
        if now - lastSeen > 1 {
          rounds += 1
          change(.rest)
        }
      } else {
        reelFrames = 0
        tracked = nil
        guard !shakeDown, now - lastClick > 0.08, let point = frame.shake() else { return }
        if let lastShake,
          hypot(lastShake.x - point.x, lastShake.y - point.y) < 12 && now - lastClick < 0.22
        {
          return
        }
        guard refreshBounds() else { return }
        missedCast = false
        lastShake = point
        let click = CGPoint(
          x: bounds.minX + point.x * bounds.width / CGFloat(frame.w),
          y: bounds.minY + point.y * bounds.height / CGFloat(frame.h))
        panel?.avoid(click)
        mouse(.mouseMoved, click)
        mouse(.leftMouseDown, click)
        held = click
        shakeDown = true
        lastClick = now
      }
    case .rest:
      // Keep the equipped rod across rounds. The hotbar can disappear during the catch animation.
      if elapsed > 1.8 && frame.selected(slot: slot) {
        retried = false
        cast()
      } else if elapsed > 4 {
        retried = false
        change(.equip)
      }
    }
  }

  private func cast() {
    guard refreshBounds() else { return }
    missedCast = false
    reelFrames = 0
    tracked = nil
    casts += 1
    hold()
    change(.cast)
  }

  private func mouse(_ type: CGEventType, _ point: CGPoint) {
    CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?
      .post(tap: .cghidEventTap)
  }

  private func hold() {
    guard held == nil else { return }
    let point = CGPoint(x: bounds.midX, y: bounds.midY)
    panel?.avoid(point)
    mouse(.mouseMoved, point)
    mouse(.leftMouseDown, point)
    held = point
  }

  private func setSpace(_ down: Bool) {
    guard spaceDown != down else { return }
    CGEvent(keyboardEventSource: nil, virtualKey: 49, keyDown: down)?.post(tap: .cghidEventTap)
    spaceDown = down
  }

  private func release() {
    setSpace(false)
    shakeDown = false
    if let held {
      mouse(.leftMouseUp, held)
      self.held = nil
    }
  }
}

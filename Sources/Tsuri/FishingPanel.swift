import AppKit
import SwiftUI

@MainActor
final class FishingPanel: NSPanel {
  private var gameFrame = CGRect.zero

  init(session: Session) {
    let host = PanelContent(rootView: FishingStatus(session: session))
    super.init(
      contentRect: NSRect(origin: .zero, size: host.fittingSize),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    isReleasedWhenClosed = false
    isOpaque = false
    backgroundColor = .clear
    hasShadow = true
    hidesOnDeactivate = false
    isMovableByWindowBackground = true
    becomesKeyOnlyIfNeeded = true
    level = .statusBar
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    contentView = host
  }

  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }

  func show(in game: CGRect) {
    position(for: game)
    orderFrontRegardless()
  }

  func position(for game: CGRect) {
    // Convert the Roblox window from Quartz to AppKit coordinates once per move.
    let top = NSScreen.screens.first?.frame.maxY ?? 0
    gameFrame = CGRect(x: game.minX, y: top - game.maxY, width: game.width, height: game.height)
    setFrameOrigin(Self.anchor(in: gameFrame, size: frame.size, right: true))
  }

  nonisolated static func anchor(in game: CGRect, size: CGSize, right: Bool) -> CGPoint {
    // Use equal margins and keep the two positions separate on narrow windows.
    let inset = min(56, max(8, game.width / 2 - size.width - 12))
    return CGPoint(
      x: right ? game.maxX - inset - size.width : game.minX + inset,
      y: game.maxY - inset - size.height)
  }

  func avoid(_ click: CGPoint) {
    let point = CGPoint(x: click.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - click.y)
    guard frame.insetBy(dx: -8, dy: -8).contains(point) else { return }
    setFrameOrigin(Self.anchor(in: gameFrame, size: frame.size, right: point.x < gameFrame.midX))
  }

  func dismiss() {
    orderOut(nil)
    contentView = nil
    close()
  }
}

private final class PanelContent: NSHostingView<FishingStatus> {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override var mouseDownCanMoveWindow: Bool { true }
}

private struct FishingStatus: View {
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @ObservedObject var session: Session

  var body: some View {
    HStack(spacing: 12) {
      Text(session.startedAt, style: .timer)
        .monospacedDigit().frame(width: 60, alignment: .center)
        .accessibilityLabel("Elapsed time")
      Divider().frame(height: 16)
      SessionMetrics(session: session)
      Button {
        session.stop()
      } label: {
        Text("Esc").font(.caption.weight(.medium))
          .foregroundStyle(.secondary)
          .padding(.horizontal, 8).frame(height: 22)
          .background(.primary.opacity(0.06), in: .rect(cornerRadius: 6))
          .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.12)) }
          .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .help("Stop fishing (Esc)")
      .accessibilityLabel("Stop fishing")
    }
    .font(.callout)
    .padding(.leading, 8).padding(.trailing, 12).frame(width: 292, height: 40)
    .background {
      let shape = RoundedRectangle(cornerRadius: 20)
      if reduceTransparency {
        shape.fill(Color(nsColor: .windowBackgroundColor))
      } else if #available(macOS 26, *) {
        Color.clear.glassEffect(.regular, in: shape)
      } else {
        shape.fill(.regularMaterial).overlay { shape.strokeBorder(.primary.opacity(0.1)) }
      }
    }
  }
}

struct SessionMetrics: View {
  @ObservedObject var session: Session

  var body: some View {
    HStack(spacing: 12) {
      metric("Casts", value: session.casts)
      metric("Rounds", value: session.rounds)
        .help("Reel rounds completed, including lost fish")
    }
    .frame(maxWidth: .infinity)
  }

  private func metric(_ label: String, value: Int) -> some View {
    HStack(spacing: 4) {
      Text(label).foregroundStyle(.secondary)
      Text(String(value)).fontWeight(.semibold).monospacedDigit()
    }
    .font(.callout).lineLimit(1)
    .accessibilityElement(children: .combine)
  }
}

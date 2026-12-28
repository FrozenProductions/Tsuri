import SwiftUI

struct ControlPanel: View {
  @ObservedObject var session: Session
  @AppStorage("rodSlot") private var slot = 1
  @State private var accessible = AXIsProcessTrusted()
  @State private var capture = CGPreflightScreenCaptureAccess()
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Namespace private var selection

  private var running: Bool { session.phase != .idle }

  private var action: (title: String, icon: String) {
    if running { return ("Stop fishing", "stop.fill") }
    if !accessible { return ("Enable Accessibility", "cursorarrow.click") }
    if !capture { return ("Enable Screen Recording", "rectangle.dashed.badge.record") }
    return ("Start fishing", "play.fill")
  }

  private var hint: String {
    if running { return "\(session.phase.rawValue) · Esc to stop" }
    if !accessible { return "Allow Tsuri to control the mouse and keyboard." }
    if !capture { return "Allow Tsuri to see Roblox, then reopen the app." }
    return session.message
  }

  var body: some View {
    VStack(spacing: 0) {
      let title = Text("Tsuri").font(.headline)
        .frame(maxWidth: .infinity).frame(height: 32).contentShape(.rect)
      if #available(macOS 15, *) {
        title.gesture(WindowDragGesture())
      } else {
        title
      }

      VStack(spacing: 8) {
        Text("Rod slot").font(.callout.weight(.medium)).foregroundStyle(.secondary)
        HStack(spacing: 0) {
          ForEach(1...9, id: \.self) { number in
            Button {
              withAnimation(reduceMotion ? nil : .snappy(duration: 0.18)) { slot = number }
            } label: {
              Text(String(number)).font(.body.weight(.medium).monospacedDigit())
                .foregroundStyle(slot == number ? .primary : .secondary)
                .frame(maxWidth: .infinity, minHeight: 28)
                .background {
                  if number == slot {
                    Capsule().fill(.primary.opacity(0.13))
                      .overlay { Capsule().strokeBorder(.primary.opacity(0.08)) }
                      .matchedGeometryEffect(id: "rod", in: selection)
                  }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Rod slot \(number)")
            .accessibilityAddTraits(slot == number ? .isSelected : [])
          }
        }
        .padding(2).background(.black.opacity(0.075), in: Capsule())
        .disabled(running)
        if running || session.casts > 0 {
          Divider().padding(.vertical, 4)
          SessionMetrics(session: session)
        }
      }
      .padding(12)
      .background(.primary.opacity(0.045), in: .rect(cornerRadius: 16))
      .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.primary.opacity(0.075)) }
      .padding(.top, 12)

      Button(action: perform) {
        Label(action.title, systemImage: action.icon).font(.body.weight(.semibold))
          .frame(maxWidth: .infinity, minHeight: 28)
      }
      .fishingAction(running ? .red : .teal)
      .keyboardShortcut(.defaultAction)
      .padding(.top, 16)

      Text(hint).font(.callout).foregroundStyle(.secondary)
        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        .padding(.top, 12)
    }
    .frame(width: 304).padding(.horizontal, 16).padding(.bottom, 16)
    .ignoresSafeArea(edges: .top)
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification))
    { _ in
      accessible = AXIsProcessTrusted()
      capture = CGPreflightScreenCaptureAccess()
    }
  }

  private func perform() {
    if running {
      session.stop()
      return
    }
    if !accessible {
      accessible = AXIsProcessTrustedWithOptions(
        ["AXTrustedCheckOptionPrompt": true] as CFDictionary)
      if !accessible { openSettings("Accessibility") }
    } else if !capture {
      capture = CGRequestScreenCaptureAccess()
      if !capture { openSettings("ScreenCapture") }
    } else {
      Task { await session.start(slot: slot) }
    }
  }

  private func openSettings(_ pane: String) {
    if let url = URL(
      string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)")
    {
      NSWorkspace.shared.open(url)
    }
  }
}

extension View {
  @ViewBuilder func fishingAction(_ color: Color) -> some View {
    if #available(macOS 26, *) {
      buttonStyle(.glassProminent).buttonBorderShape(.capsule).controlSize(.large).tint(color)
    } else {
      buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large).tint(color)
    }
  }
}

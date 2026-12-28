import SwiftUI

@main
struct TsuriApp: App {
  @StateObject private var session = Session()

  var body: some Scene {
    Window("Tsuri", id: "main") {
      ControlPanel(session: session)
        .modifier(WindowSurface())
        .onDisappear { session.stop() }
        .onReceive(
          NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
        ) { _ in
          session.stop()
        }
    }
    .windowStyle(.hiddenTitleBar)
    .defaultPosition(.center)
    .windowResizability(.contentSize)
  }
}

private struct WindowSurface: ViewModifier {
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  func body(content: Content) -> some View {
    if #available(macOS 15, *), !reduceTransparency {
      content.containerBackground(.regularMaterial, for: .window)
    } else {
      content
    }
  }
}

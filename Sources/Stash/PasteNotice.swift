import AppKit
import SwiftUI

/// A brief glass notice shown when Stash copied something but couldn't paste it, because
/// macOS hasn't granted (or no longer grants) the Accessibility permission auto-paste needs.
/// Clicking it opens the right System Settings pane.
@MainActor
enum PasteNotice {
    private static var panel: NSPanel?
    private static var hideTask: Task<Void, Never>?

    static func show() {
        let panel = panel ?? makePanel()
        self.panel = panel
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            panel.setFrameOrigin(
                NSPoint(x: visible.midX - panel.frame.width / 2, y: visible.maxY - panel.frame.height - 12))
        }
        panel.alphaValue = 1
        panel.orderFrontRegardless()

        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            hide()
        }
    }

    private static func hide() {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            panel?.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated { panel?.orderOut(nil) }
        }
    }

    private static func makePanel() -> NSPanel {
        let size = NSSize(width: 470, height: 92)
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        let hosting = FirstClickHostingView(
            rootView: NoticeView {
                Paster.openAccessibilitySettings()
                hide()
            })
        hosting.sizingOptions = []
        panel.contentView = hosting
        return panel
    }
}

/// Stash is a background app, so without this the first click would only focus the notice.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct NoticeView: View {
    let openSettings: () -> Void

    var body: some View {
        Button(action: openSettings) {
            HStack(spacing: 12) {
                SymbolTile(symbol: "hand.raised.fill", tint: .orange, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Copied, but Stash can't paste")
                        .font(.system(size: 14, weight: .semibold))
                    Text("Turn on Stash in Privacy & Security › Accessibility. Click to open.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
        .padding(8)
    }
}

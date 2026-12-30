import AppKit
import SwiftUI
import QuartzCore

private final class FloatingAlertPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
public final class AlertPanelController {
    private let store: AlertStore
    private var panel: FloatingAlertPanel?
    private var isVisibleOnScreen: Bool = false
    private var hideGeneration: Int = 0

    /// Margin between the bottom-right corner of the front card and the screen's visible edges.
    private let screenRightMargin: CGFloat = 24
    private let screenBottomMargin: CGFloat = 24

    public init(store: AlertStore) {
        self.store = store
    }

    public func presentForNewAlert() {
        ensurePanelCreated()
        guard let panel else { return }

        hideGeneration &+= 1
        let target = computeTargetFrame()

        if !isVisibleOnScreen || !panel.isVisible {
            // Position off toward the bottom-right edge and slide out + fade in
            let startFrame = target.offsetBy(dx: 130, dy: 0)
            panel.setFrame(startFrame, display: false)
            panel.alphaValue = 0.0
            panel.orderFrontRegardless()
            isVisibleOnScreen = true

            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.42
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.30, 1.0)
                panel.animator().setFrame(target, display: true)
                panel.animator().alphaValue = 1.0
            }
        } else {
            // Already visible: ensure anchored smoothly at bottom-right target frame and front-most
            panel.orderFrontRegardless()
            if panel.frame != target || panel.alphaValue < 1.0 {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.25
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    panel.animator().setFrame(target, display: true)
                    panel.animator().alphaValue = 1.0
                }
            }
        }
    }

    public func bringToFrontIfActive() {
        guard store.hasAlerts else { return }
        presentForNewAlert()
    }

    public func handleUserDismissTop() {
        guard store.hasAlerts else { return }

        if store.count > 1 {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                store.dismissTop()
            }
        } else {
            // Last card dismissed: immediately update store (clears menu bar badge)
            // and smoothly slide + fade panel back into bottom-right edge
            store.dismissTop()
            slideOutAndHide()
        }
    }

    private func slideOutAndHide() {
        guard let panel, isVisibleOnScreen else { return }
        isVisibleOnScreen = false
        hideGeneration &+= 1
        let currentGen = hideGeneration

        let exitFrame = computeTargetFrame().offsetBy(dx: 115, dy: 0)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.26
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.32, 0.0, 0.67, 0.0)
            panel.animator().setFrame(exitFrame, display: true)
            panel.animator().alphaValue = 0.0
        } completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, self.hideGeneration == currentGen, !self.store.hasAlerts else { return }
                self.panel?.orderOut(nil)
            }
        }
    }

    private func ensurePanelCreated() {
        guard panel == nil else { return }

        let initialRect = NSRect(
            x: 0,
            y: 0,
            width: AlertDeckView.panelWidth,
            height: AlertDeckView.panelHeight
        )

        let p = FloatingAlertPanel(
            contentRect: initialRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false // SwiftUI cards render their own shadows + glowing halo cleanly
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.becomesKeyOnlyIfNeeded = true
        p.acceptsMouseMovedEvents = true
        p.isMovableByWindowBackground = false

        let rootView = AlertDeckView(
            store: store,
            onDismissTop: { [weak self] in
                self?.handleUserDismissTop()
            }
        )
        let hostingView = FirstMouseHostingView(rootView: rootView)
        hostingView.frame = initialRect
        p.contentView = hostingView

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.repositionForScreenChange()
            }
        }

        self.panel = p
    }

    private func repositionForScreenChange() {
        guard let panel, isVisibleOnScreen, store.hasAlerts else { return }
        panel.setFrame(computeTargetFrame(), display: true)
    }

    private func computeTargetFrame() -> NSRect {
        let targetScreen = NSScreen.main ?? NSScreen.screens.first
        let visible = targetScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let width = AlertDeckView.panelWidth
        let height = AlertDeckView.panelHeight

        // AlertDeckView insets the front card by `glowPadding` from the bottom-right corner of the panel,
        // so offset by (screenMargin - glowPadding) to achieve exact `screenMargin` from screen edges.
        let extraRight = max(0, screenRightMargin - AlertDeckView.glowPadding)
        let extraBottom = max(0, screenBottomMargin - AlertDeckView.glowPadding)

        let x = visible.maxX - width - extraRight
        let y = visible.minY + extraBottom
        return NSRect(x: x, y: y, width: width, height: height)
    }
}

/// Ensures single-click interaction on Dismiss and deck navigation buttons even when another app is active.
private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}

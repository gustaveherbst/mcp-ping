import AppKit
import SwiftUI
#if canImport(MCPPingCore)
import MCPPingCore
#endif

@main
@MainActor
final class MCPPingApp: NSObject, NSApplicationDelegate, AlertDispatcher {
    private let alertStore = AlertStore()
    private var panelController: AlertPanelController!
    private var httpServer: AlertHTTPServer!

    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var globalMouseMonitor: Any?
    private var localKeyMonitor: Any?

    static func main() {
        let app = NSApplication.shared
        let delegate = MCPPingApp()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        panelController = AlertPanelController(store: alertStore)

        alertStore.onAlertsChanged = { [weak self] in
            self?.updateStatusBarAppearance()
        }

        alertStore.onNewAlertArrived = { [weak self] _ in
            guard let self else { return }
            SoundPlayer.shared.playAlertChime()
            self.panelController.presentForNewAlert()
            self.updateStatusBarAppearance()
        }

        // Start MCP + REST HTTP server immediately upon launch on an available port
        httpServer = AlertHTTPServer(dispatcher: self)
        do {
            let boundPort = try httpServer.start(preferredPort: 7464)
            let host = NetworkUtils.primaryHostAddress()
            NSLog("MCPPing started — MCP: http://\(host):\(boundPort)/mcp | REST: http://\(host):\(boundPort)/api/alert")
        } catch {
            NSLog("MCPPing failed to start server: \(error.localizedDescription)")
        }

        setupStatusBarItem()
        setupPopover()
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let monitor = globalMouseMonitor {
            NSEvent.removeMonitor(monitor)
            globalMouseMonitor = nil
        }
        if let keyMon = localKeyMonitor {
            NSEvent.removeMonitor(keyMon)
            localKeyMonitor = nil
        }
        httpServer?.stop()
    }

    // MARK: - AlertDispatcher

    func dispatchAlert(
        agent: String,
        task: String,
        neededFromUser: String?,
        informationalOnly: Bool?
    ) -> (item: AlertItem, activeCount: Int) {
        let item = AlertItem(
            agent: agent,
            task: task,
            neededFromUser: neededFromUser,
            informationalOnly: informationalOnly
        )
        let inserted = alertStore.enqueue(item)
        return (inserted, alertStore.count)
    }

    func currentAlertCount() -> Int {
        alertStore.count
    }

    // MARK: - Status Bar & Dropdown Popover

    private func setupStatusBarItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(toggleDropdown(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageLeading
            button.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
            button.toolTip = "MCPPing — MCP & REST Alert Server"
        }
        updateStatusBarAppearance()
    }

    private func setupPopover() {
        popover.behavior = .transient
        popover.animates = true
        refreshPopoverContent()

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.modifierFlags.contains(.command),
               event.charactersIgnoringModifiers?.lowercased() == "q" {
                self?.quitApp()
                return nil
            }
            return event
        }
    }

    private func refreshPopoverContent() {
        let host = NetworkUtils.primaryHostAddress()
        let port = httpServer?.port ?? 0
        let running = httpServer?.isRunning ?? false

        let view = MenuDropdownView(
            store: alertStore,
            hostAddress: host,
            port: port,
            isServerRunning: running,
            onShowAlerts: { [weak self] in
                self?.closePopover()
                self?.panelController.bringToFrontIfActive()
            },
            onQuit: { [weak self] in
                self?.quitApp()
            }
        )
        popover.contentViewController = NSHostingController(rootView: view)
    }

    private func updateStatusBarAppearance() {
        guard let button = statusItem?.button else { return }
        let count = alertStore.count
        button.image = MenuBarIconRenderer.makeIcon(activeAlertCount: count)
        button.title = count > 0 ? " \(count)" : ""
    }

    @objc private func toggleDropdown(_ sender: AnyObject?) {
        if popover.isShown {
            closePopover()
        } else {
            openPopover()
        }
    }

    private func openPopover() {
        guard let button = statusItem.button else { return }
        refreshPopoverContent()
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()

        if globalMouseMonitor == nil {
            globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                Task { @MainActor in
                    self?.closePopover()
                }
            }
        }
    }

    private func closePopover() {
        if popover.isShown {
            popover.performClose(nil)
        }
        if let monitor = globalMouseMonitor {
            NSEvent.removeMonitor(monitor)
            globalMouseMonitor = nil
        }
    }

    private func quitApp() {
        closePopover()
        httpServer?.stop()
        NSApplication.shared.terminate(nil)
    }
}

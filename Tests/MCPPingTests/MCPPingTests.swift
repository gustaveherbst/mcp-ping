import XCTest
import SwiftUI
import AppKit
@testable import MCPPingCore

@MainActor
private final class MockDispatcher: AlertDispatcher {
    let store = AlertStore()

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
        let inserted = store.enqueue(item)
        return (inserted, store.count)
    }

    func currentAlertCount() -> Int {
        store.count
    }
}

final class MCPPingTests: XCTestCase {

    @MainActor
    func testAlertDeckStackingNavigationAndDismissal() {
        let store = AlertStore()
        XCTAssertFalse(store.hasAlerts)

        let a1 = store.enqueue(AlertItem(agent: "Agent 1", task: "Task 1", neededFromUser: "Approve step 1"))
        let a2 = store.enqueue(AlertItem(agent: "Agent 2", task: "Task 2", informationalOnly: true))
        let a3 = store.enqueue(AlertItem(agent: "Agent 3", task: "Task 3", neededFromUser: "Provide API token"))

        XCTAssertEqual(store.count, 3)
        // Newest alert (a3) is on top of the stack (depth 0)
        XCTAssertEqual(store.topAlert?.id, a3.id)
        XCTAssertEqual(store.deckDepth(of: a3), 0)
        XCTAssertEqual(store.deckDepth(of: a2), 1)
        XCTAssertEqual(store.deckDepth(of: a1), 2)

        // Informational flag verification
        XCTAssertTrue(a2.informationalOnly)
        XCTAssertNil(a2.neededFromUser)
        XCTAssertFalse(a3.informationalOnly)
        XCTAssertEqual(a3.neededFromUser, "Provide API token")

        // Navigate forward through the deck
        store.nextCard()
        XCTAssertEqual(store.topAlert?.id, a2.id)
        XCTAssertEqual(store.deckDepth(of: a2), 0)
        XCTAssertEqual(store.deckDepth(of: a1), 1)
        XCTAssertEqual(store.deckDepth(of: a3), 2)

        // Navigate backward
        store.previousCard()
        XCTAssertEqual(store.topAlert?.id, a3.id)

        // Click peeking card a1 directly to bring to top
        store.bringToTop(id: a1.id)
        XCTAssertEqual(store.topAlert?.id, a1.id)
        XCTAssertEqual(store.deckDepth(of: a1), 0)

        // Dismiss top card (a1) -> remaining 2 cards
        store.dismissTop()
        XCTAssertEqual(store.count, 2)
        XCTAssertFalse(store.alerts.contains(where: { $0.id == a1.id }))

        store.dismissTop()
        store.dismissTop()
        XCTAssertEqual(store.count, 0)
        XCTAssertFalse(store.hasAlerts)
    }

    func testMCPStreamableHTTPAndRESTEndpoints() async throws {
        let dispatcher = await MainActor.run { MockDispatcher() }
        let server = await MainActor.run { AlertHTTPServer(dispatcher: dispatcher) }
        let port = try server.start(preferredPort: 0)
        defer { server.stop() }

        XCTAssertGreaterThan(port, 0)

        // Test over detected primary host IP (verifying remote-host interface binding!)
        let host = NetworkUtils.primaryHostAddress()
        let mcpURL = URL(string: "http://\(host):\(port)/mcp")!
        let restURL = URL(string: "http://\(host):\(port)/api/alert")!

        // 1. MCP initialize
        var initReq = URLRequest(url: mcpURL)
        initReq.httpMethod = "POST"
        initReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        initReq.httpBody = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0",
            "id": 1,
            "method": "initialize",
            "params": [
                "protocolVersion": "2025-03-26",
                "capabilities": [:],
                "clientInfo": ["name": "TestAgent", "version": "1.0"]
            ]
        ])

        let (initData, initResp) = try await URLSession.shared.data(for: initReq)
        let httpInit = try XCTUnwrap(initResp as? HTTPURLResponse)
        XCTAssertEqual(httpInit.statusCode, 200)
        let sessionId = try XCTUnwrap(httpInit.value(forHTTPHeaderField: "Mcp-Session-Id"))
        XCTAssertFalse(sessionId.isEmpty)

        let initJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: initData) as? [String: Any])
        let initResult = try XCTUnwrap(initJSON["result"] as? [String: Any])
        XCTAssertEqual(initResult["protocolVersion"] as? String, "2025-03-26")

        // 2. MCP notifications/initialized -> 202 Accepted
        var notifReq = URLRequest(url: mcpURL)
        notifReq.httpMethod = "POST"
        notifReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        notifReq.setValue(sessionId, forHTTPHeaderField: "Mcp-Session-Id")
        notifReq.httpBody = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0",
            "method": "notifications/initialized"
        ])
        let (_, notifResp) = try await URLSession.shared.data(for: notifReq)
        XCTAssertEqual((notifResp as? HTTPURLResponse)?.statusCode, 202)

        // 3. MCP tools/list
        var listReq = URLRequest(url: mcpURL)
        listReq.httpMethod = "POST"
        listReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        listReq.setValue(sessionId, forHTTPHeaderField: "Mcp-Session-Id")
        listReq.httpBody = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0",
            "id": 2,
            "method": "tools/list"
        ])
        let (listData, _) = try await URLSession.shared.data(for: listReq)
        let listJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: listData) as? [String: Any])
        let listResult = try XCTUnwrap(listJSON["result"] as? [String: Any])
        let tools = try XCTUnwrap(listResult["tools"] as? [[String: Any]])
        XCTAssertEqual(tools.first?["name"] as? String, "send_alert")

        // 4. MCP tools/call send_alert
        var callReq = URLRequest(url: mcpURL)
        callReq.httpMethod = "POST"
        callReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        callReq.setValue(sessionId, forHTTPHeaderField: "Mcp-Session-Id")
        callReq.httpBody = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0",
            "id": 3,
            "method": "tools/call",
            "params": [
                "name": "send_alert",
                "arguments": [
                    "agent": "Claude Code",
                    "task": "Database Schema Migration",
                    "needed_from_user": "Confirm destructive column drop on staging",
                    "informational_only": false
                ]
            ]
        ])
        let (callData, callResp) = try await URLSession.shared.data(for: callReq)
        XCTAssertEqual((callResp as? HTTPURLResponse)?.statusCode, 200)
        let callJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: callData) as? [String: Any])
        let callResult = try XCTUnwrap(callJSON["result"] as? [String: Any])
        XCTAssertEqual(callResult["isError"] as? Bool, false)

        // 5. REST POST /api/alert (informational)
        var restReq = URLRequest(url: restURL)
        restReq.httpMethod = "POST"
        restReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        restReq.httpBody = try JSONSerialization.data(withJSONObject: [
            "agent": "CI Release Pipeline",
            "task": "Signed universal macOS DMG artifact uploaded",
            "informational_only": true
        ])
        let (restData, restResp) = try await URLSession.shared.data(for: restReq)
        XCTAssertEqual((restResp as? HTTPURLResponse)?.statusCode, 200)
        let restJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: restData) as? [String: Any])
        XCTAssertEqual(restJSON["ok"] as? Bool, true)
        XCTAssertEqual(restJSON["active_alerts"] as? Int, 2)

        let totalInStore = await MainActor.run { dispatcher.store.count }
        XCTAssertEqual(totalInStore, 2)
    }

    @MainActor
    func testVisualSnapshotsRenderCleanly() throws {
        let store = AlertStore()
        _ = store.enqueue(AlertItem(
            agent: "Nightly Benchmark",
            task: "Completed 1,240 evaluation suites across 4 clusters",
            informationalOnly: true
        ))
        _ = store.enqueue(AlertItem(
            agent: "Cursor Agent",
            task: "OAuth Callback Refactor",
            neededFromUser: "Paste staging client secret into .env.local"
        ))
        _ = store.enqueue(AlertItem(
            agent: "Deploy Bot",
            task: "Kubernetes Canary Rollout",
            neededFromUser: "Approve promotion from 10% canary to 100% production"
        ))
        _ = store.enqueue(AlertItem(
            agent: "Antigravity",
            task: "Production Database Migration",
            neededFromUser: "Review migration diff and confirm execution in terminal"
        ))

        let deckView = AlertDeckView(store: store, onDismissTop: {})
            .environment(\.colorScheme, .dark)

        let deckRenderer = ImageRenderer(content: deckView)
        deckRenderer.scale = 2.0
        let deckCG = try XCTUnwrap(deckRenderer.cgImage)
        XCTAssertGreaterThan(deckCG.width, 400)

        let dropdownView = MenuDropdownView(
            store: store,
            hostAddress: NetworkUtils.primaryHostAddress(),
            port: 7464,
            isServerRunning: true,
            onShowAlerts: {},
            onQuit: {}
        )
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.colorScheme, .dark)

        let dropdownRenderer = ImageRenderer(content: dropdownView)
        dropdownRenderer.scale = 2.0
        let dropdownCG = try XCTUnwrap(dropdownRenderer.cgImage)
        XCTAssertGreaterThan(dropdownCG.width, 300)

        // Save snapshots if SNAPSHOT_OUT_DIR env var is provided
        if let outDir = ProcessInfo.processInfo.environment["SNAPSHOT_OUT_DIR"] {
            try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
            try saveCGImage(deckCG, to: "\(outDir)/deck_preview.png")
            try saveCGImage(dropdownCG, to: "\(outDir)/dropdown_preview.png")

            // Also render informational-only top card snapshot
            store.bringToTop(id: store.alerts.last!.id)
            let infoRenderer = ImageRenderer(content: AlertDeckView(store: store, onDismissTop: {}).environment(\.colorScheme, .dark))
            infoRenderer.scale = 2.0
            if let infoCG = infoRenderer.cgImage {
                try saveCGImage(infoCG, to: "\(outDir)/deck_info_preview.png")
            }
        }
    }

    private func saveCGImage(_ cgImage: CGImage, to path: String) throws {
        let rep = NSBitmapImageRep(cgImage: cgImage)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: path))
    }
}

import SwiftUI
import AppKit

public struct MenuDropdownView: View {
    @ObservedObject var store: AlertStore
    let hostAddress: String
    let port: UInt16
    let isServerRunning: Bool
    let onShowAlerts: () -> Void
    let onQuit: () -> Void

    @State private var copiedMCP: Bool = false
    @State private var copiedREST: Bool = false

    private var mcpURL: String {
        "http://\(hostAddress):\(port)/mcp"
    }

    private var restURL: String {
        "http://\(hostAddress):\(port)/api/alert"
    }

    public init(
        store: AlertStore,
        hostAddress: String,
        port: UInt16,
        isServerRunning: Bool,
        onShowAlerts: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.store = store
        self.hostAddress = hostAddress
        self.port = port
        self.isServerRunning = isServerRunning
        self.onShowAlerts = onShowAlerts
        self.onQuit = onQuit
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection

            Divider()
                .overlay(Color.primary.opacity(0.08))

            EndpointCopyCard(
                title: "MCP Endpoint",
                subtitle: "Remote MCP • Streamable HTTP & SSE",
                endpoint: mcpURL,
                isCopied: copiedMCP,
                onCopy: {
                    copyToClipboard(mcpURL)
                    withAnimation(.easeInOut(duration: 0.18)) {
                        copiedMCP = true
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            copiedMCP = false
                        }
                    }
                }
            )

            EndpointCopyCard(
                title: "REST Endpoint",
                subtitle: "HTTP POST JSON",
                endpoint: restURL,
                isCopied: copiedREST,
                onCopy: {
                    copyToClipboard(restURL)
                    withAnimation(.easeInOut(duration: 0.18)) {
                        copiedREST = true
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            copiedREST = false
                        }
                    }
                }
            )

            Divider()
                .overlay(Color.primary.opacity(0.08))

            footerSection
        }
        .padding(14)
        .frame(width: 386)
    }

    private var headerSection: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.11, green: 0.14, blue: 0.24),
                                Color(red: 0.16, green: 0.20, blue: 0.35)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 32, height: 32)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color(red: 0.24, green: 0.84, blue: 0.98).opacity(0.55), lineWidth: 1)
                    )

                Image(systemName: "waveform.path.ecg.rectangle")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color(red: 0.28, green: 0.88, blue: 0.99))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("MCPPing")
                    .font(.system(size: 13.5, weight: .bold))

                HStack(spacing: 5) {
                    Circle()
                        .fill(isServerRunning ? Color.green : Color.red)
                        .frame(width: 6.5, height: 6.5)
                    Text(isServerRunning ? "Listening on port \(String(port))" : "Server offline")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            if store.count > 0 {
                Button(action: onShowAlerts) {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(Color(red: 1.0, green: 0.36, blue: 0.28))
                            .frame(width: 6, height: 6)
                        Text("\(store.count) Active")
                            .font(.system(size: 11, weight: .semibold))
                            .monospacedDigit()
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color(red: 1.0, green: 0.36, blue: 0.28).opacity(0.15))
                    )
                }
                .buttonStyle(.plain)
                .help("Bring active alert stack to front")
            }
        }
    }

    private var footerSection: some View {
        HStack {
            Button(action: onQuit) {
                HStack(spacing: 7) {
                    Image(systemName: "power")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text("Quit")
                        .font(.system(size: 12.5, weight: .medium))
                    Spacer()
                    Text("⌘Q")
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity)
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(DropdownRowButtonStyle())
            .keyboardShortcut("q", modifiers: [.command])
        }
    }

    private func copyToClipboard(_ value: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(value, forType: .string)
    }
}

private struct EndpointCopyCard: View {
    let title: String
    let subtitle: String
    let endpoint: String
    let isCopied: Bool
    let onCopy: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Text(subtitle)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Text(endpoint)
                    .font(.system(size: 11.2, weight: .medium, design: .monospaced))
                    .foregroundStyle(.primary.opacity(0.92))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Button(action: onCopy) {
                    HStack(spacing: 4) {
                        Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(isCopied ? "Copied" : "Copy")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(isCopied ? Color.green : Color.accentColor)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(
                                isCopied
                                ? Color.green.opacity(0.15)
                                : Color.accentColor.opacity(0.13)
                            )
                    )
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .onTapGesture {
                onCopy()
            }
        }
    }
}

private struct DropdownRowButtonStyle: ButtonStyle {
    @State private var isHovered: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        configuration.isPressed
                        ? Color.primary.opacity(0.14)
                        : (isHovered ? Color.primary.opacity(0.08) : Color.clear)
                    )
            )
            .onHover { hovering in
                isHovered = hovering
            }
    }
}

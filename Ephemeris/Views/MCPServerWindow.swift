import SwiftUI
import AppKit

/// In-app surface for the embedded MCP server + one-click installers for Claude
/// Code, Codex (which also runs inside the ChatGPT desktop app), and
/// Claude Desktop.
///
/// Per design §5.4 + the user-feedback: setup must be one button. Each tile
/// invokes `MCPClientInstaller`, which writes the client's config file through a
/// user-mediated NSOpenPanel. Claude Code and Codex are pointed at the embedded
/// server's local address; Claude Desktop launches the bundled helper.
struct MCPServerWindow: View {
    // Optional: if EphemerisLibrary failed to open, no server was created and the
    // environment carries no MCPEmbeddedServer. A non-optional @Environment would
    // hard-crash here when macOS restores this window scene.
    @Environment(MCPEmbeddedServer.self) private var server: MCPEmbeddedServer?
    @State private var installInProgress: MCPClientInstaller.Target?
    @State private var installResult: MCPClientInstaller.InstallResult?
    @State private var installError: String?

    private var bundledBinary: URL? {
        MCPClientInstaller.bundledHelperBinary()
    }

    var body: some View {
        Group {
            if let server {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        header
                        Divider()
                        statusSection(server)
                        Divider()
                        connectSection
                        Divider()
                        toolsSection
                        Divider()
                        advancedDisclosure(server)
                    }
                    .padding(24)
                    .frame(maxWidth: 660)
                }
            } else {
                ContentUnavailableView(
                    "MCP server unavailable",
                    systemImage: "bubble.left.and.text.bubble.right",
                    description: Text("Ephemeris couldn't open its library, so the embedded MCP server isn't running. Quit and reopen Ephemeris; if this keeps happening the library store may be damaged.")
                )
            }
        }
        .navigationTitle("MCP Server")
        .alert(
            installError ?? "",
            isPresented: Binding(
                get: { installError != nil },
                set: { if !$0 { installError = nil } }
            )
        ) {
            Button("OK") { installError = nil }
        }
        .sheet(isPresented: Binding(
            get: { installResult != nil },
            set: { if !$0 { installResult = nil } }
        )) {
            if let result = installResult {
                InstallSuccessSheet(result: result) {
                    installResult = nil
                }
            }
        }
    }

    // MARK: - Header / status

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "bubble.left.and.text.bubble.right")
                    .font(.title2)
                    .foregroundStyle(.blue)
                    .accessibilityHidden(true)
                Text("Connect an assistant")
                    .font(.title2.weight(.semibold))
            }
            Text("Let Claude or Codex read your library directly, so you can ask about a night instead of describing it. Choose an app below and Ephemeris handles the configuration in one click.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private func statusSection(_ server: MCPEmbeddedServer) -> some View {
        HStack(spacing: 14) {
            statusIndicator(server)
            Spacer()
            if let last = server.lastConnectionAt {
                VStack(alignment: .trailing, spacing: 1) {
                    Text("\(server.requestCount) requests").font(.caption.monospacedDigit())
                    Text("Last \(last.formatted(date: .omitted, time: .shortened))")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }

    @ViewBuilder
    private func statusIndicator(_ server: MCPEmbeddedServer) -> some View {
        switch server.status {
        case .running(let port):
            HStack(spacing: 6) {
                Circle().fill(.green).frame(width: 8, height: 8)
                Text("HTTP server running on 127.0.0.1:\(port)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        case .stopped:
            HStack(spacing: 6) {
                Circle().fill(.secondary).frame(width: 8, height: 8)
                Text("Server stopped").font(.callout).foregroundStyle(.secondary)
            }
        case .starting:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Starting…").font(.callout).foregroundStyle(.secondary)
            }
        case .failed(let message):
            HStack(spacing: 6) {
                Circle().fill(.red).frame(width: 8, height: 8)
                Text("Failed: \(message)").font(.caption).foregroundStyle(.red)
            }
        }
    }

    // MARK: - Connect buttons

    private var connectSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                connectTile(target: .claudeCode, icon: "terminal", iconTint: .green)
                connectTile(target: .codex, icon: "bubble.left.and.bubble.right", iconTint: .teal)
            }
            connectTile(target: .claudeDesktop, icon: "macwindow", iconTint: .orange)
            if bundledBinary == nil {
                Text("The helper that Claude Desktop launches was not found inside the app bundle, so that tile is unavailable. Claude Code and Codex do not need it. (Dev fallback: build `tools/ephemeris-mcp/` with `swift build -c release`.)")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
            }
            Text("Claude Code and Codex share one connection: both talk to the server in this window, so Ephemeris needs to be open while you use them, and connecting starts the server if it is off. The Codex tile covers Codex tasks in the ChatGPT desktop app, the Codex CLI, and the Codex IDE extension, which read the same file. An ordinary ChatGPT chat does not read that file and needs a tunnel instead (see docs/chatgpt-connector.md). Claude Desktop launches a small helper instead and works with Ephemeris closed.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("You'll see one macOS file-access prompt per app. That grants Ephemeris permission to add its entry to the app's config file; everything else in the file stays as it is, and a backup is kept beside it.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Text("Every connection is read-only: an assistant can browse your library and statistics but never writes to it. Add annotations in the Log Library window.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
        }
    }

    private func connectTile(target: MCPClientInstaller.Target,
                             icon: String,
                             iconTint: Color) -> some View {
        Button {
            startInstall(target)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: icon)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(iconTint)
                        .accessibilityHidden(true)
                    Text("Connect to \(target.displayName)")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Spacer(minLength: 0)
                    if installInProgress == target {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.right.circle.fill")
                            .foregroundStyle(iconTint)
                            .accessibilityHidden(true)
                    }
                }
                Text("Adds an entry to \(target.configDisplayPath)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(iconTint.opacity(0.3), lineWidth: 1)
            )
            .overlay(alignment: .leading) {
                Rectangle()
                    .fill(iconTint)
                    .frame(width: 3)
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 10, bottomLeadingRadius: 10))
            }
        }
        .buttonStyle(.plain)
        .disabled(installInProgress != nil
                  || server == nil
                  || (!target.usesSharedEndpoint && bundledBinary == nil))
    }

    private func startInstall(_ target: MCPClientInstaller.Target) {
        installInProgress = target
        Task { @MainActor in
            do {
                // The shared-endpoint clients need the real port and token, so
                // bring the server up first. Claude Desktop needs neither.
                var endpoint: MCPClientInstaller.Endpoint?
                if target.usesSharedEndpoint, let server, let url = await server.ensureRunning() {
                    endpoint = MCPClientInstaller.Endpoint(url: url, token: server.requiredAccessToken)
                }
                let result = try await MCPClientInstaller.install(target, endpoint: endpoint)
                installResult = result
            } catch let err as MCPClientInstaller.InstallError {
                if case .userCancelled = err {} else {
                    installError = err.errorDescription ?? "Install failed."
                }
            } catch {
                installError = "\(error)"
            }
            installInProgress = nil
        }
    }

    // MARK: - Tools list

    private var toolsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionTitle("Available tools")
            Text("\(MCPTools.all.count) read-only tools. Every observation carries a `source_authority`, so an assistant can tell advice documented by PHD2 apart from heuristics.")
                .font(.caption)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 3) {
                toolRow("get_corpus_summary", "High-level inventory, a useful first call")
                toolRow("list_rigs, get_rig", "Rig profiles with imaging-train values")
                toolRow("list_nights, get_night", "Per-night rollups (RMS, integration, target, sub-quality)")
                toolRow("list_sessions", "Per-session detail with pointing context")
                toolRow("list_observations, get_observation", "Recommender output with severity and source authority")
                toolRow("list_annotations", "Equipment changes and notes you recorded")
                toolRow("list_ga_results", "Guiding Assistant runs, PHD2's own numbers")
                toolRow("list_targets", "Sessions grouped by sky object")
                toolRow("get_aggregate_stats", "Median / p75 / p90 RMS across a rig's nights")
                toolRow("get_help_topic", "Title and summary of a help topic")
                toolRow("search, fetch", "Free-text lookup and the full record behind a result")
            }
            .font(.caption)
        }
    }

    // MARK: - Advanced

    private func advancedDisclosure(_ server: MCPEmbeddedServer) -> some View {
        @Bindable var server = server
        return DisclosureGroup {
            VStack(alignment: .leading, spacing: 8) {
                Text("Privacy: localhost (127.0.0.1) only. No outbound network. No telemetry.")
                if let url = server.connectionURL {
                    Text("Server address (for any app that accepts a local MCP address): \(url.absoluteString)")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.tertiary)
                        .textSelection(.enabled)
                    HStack(spacing: 8) {
                        Button("Copy address") {
                            copyToPasteboard(url.absoluteString)
                        }
                        Button("Copy Claude Code command") {
                            copyToPasteboard(MCPClientConfig.claudeCodeCommand(
                                for: MCPClientInstaller.Endpoint(url: url, token: server.requiredAccessToken)))
                        }
                        .help("A terminal command that adds this server to Claude Code, for when you would rather not grant file access")
                    }
                    .controlSize(.small)
                }
                Text("Helper binary (Claude Desktop): \(bundledBinary?.path ?? "(not located)")")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.tertiary)

                Toggle("Require access token on HTTP requests", isOn: $server.requireAuth)
                    .font(.caption)
                    .padding(.top, 4)
                if server.requireAuth {
                    HStack(spacing: 8) {
                        Text("Token: \(String(server.accessToken.prefix(8)))…")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.tertiary)
                        Button("Copy token") {
                            copyToPasteboard(server.accessToken)
                        }
                        .controlSize(.small)
                        Button("Regenerate") {
                            server.regenerateToken()
                        }
                        .controlSize(.small)
                    }
                    Text("Apps send it as `Authorization: Bearer <token>`; the connect tiles above write it for you. After you regenerate the token or change this setting, connect Claude Code and Codex again so they pick up the change. Keep the token on if you ever publish the server through a tunnel (see docs/chatgpt-connector.md).")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Server controls:")
                    .font(.caption)
                    .padding(.top, 4)
                HStack {
                    Button(server.status == .stopped ? "Start server" : "Restart server") {
                        if server.status == .stopped { server.setEnabled(true) } else { server.restart() }
                    }
                    Button("Stop", role: .destructive) {
                        server.setEnabled(false)
                    }
                    .disabled(server.status == .stopped)
                }
                Text(server.isEnabled
                     ? "The server starts automatically when Ephemeris launches."
                     : "The server is off and stays off across launches until you start it.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .font(.caption)
        } label: {
            Text("Advanced")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Helpers

    private func copyToPasteboard(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }

    private func sectionTitle(_ s: String) -> some View {
        Text(s.uppercased())
            .font(.caption.weight(.semibold))
            .tracking(0.5)
            .foregroundStyle(.secondary)
    }

    private func toolRow(_ name: String, _ description: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(name)
                .font(.caption.monospaced())
                .frame(width: 230, alignment: .leading)
            Text(description)
                .foregroundStyle(.secondary)
        }
    }
}

/// Success sheet shown after a successful install. Tells the user to restart
/// the target Claude client and explains what tools they'll see.
private struct InstallSuccessSheet: View {
    let result: MCPClientInstaller.InstallResult
    let onDismiss: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title)
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(result.wasFirstInstall
                         ? "Connected to \(result.target.displayName)"
                         : "Updated \(result.target.displayName) connector")
                        .font(.headline)
                    Text(result.target.usesSharedEndpoint
                         ? "Restart \(result.target.displayName) to see the Ephemeris tools appear. Keep Ephemeris open while you use them."
                         : "Restart \(result.target.displayName) to see the Ephemeris tools appear.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                row("Config file", value: result.configFileURL.path)
                row(result.target.usesSharedEndpoint ? "Server address" : "Helper binary",
                    value: result.connection)
            }
            .font(.caption.monospaced())
            HStack {
                Button("Reveal config in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([result.configFileURL])
                }
                Spacer()
                Button("Done") {
                    onDismiss()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 540)
    }

    private func row(_ label: String, value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .frame(width: 100, alignment: .leading)
                .foregroundStyle(.secondary)
            Text(value)
                .textSelection(.enabled)
                .lineLimit(2)
                .truncationMode(.middle)
        }
    }
}

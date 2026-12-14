import Foundation
import Network
import SwiftData
import Observation

/// Embedded MCP server. Listens on localhost over HTTP and handles JSON-RPC requests
/// per the MCP Streamable HTTP transport (POST → JSON response, synchronous).
///
/// Per design doc §5.4 + the embedded-MCP feedback memory: the app hosts the server
/// itself rather than shipping a separate stdio binary. Clients that accept a
/// local address (Claude Code, and Codex including Codex tasks in the ChatGPT desktop app) connect straight to
/// http://127.0.0.1:PORT/mcp; Claude Desktop still goes through the stdio helper.
///
/// Network: 127.0.0.1 only (no external interfaces). Requires
/// `com.apple.security.network.server` entitlement.
@Observable
@MainActor
final class MCPEmbeddedServer {
    enum Status: Equatable {
        case stopped
        case starting
        case running(port: UInt16)
        case failed(String)
    }

    var status: Status = .stopped
    var requestCount: Int = 0
    var lastConnectionAt: Date?

    /// The library container the server reads from. Same one the app uses, so writes
    /// from the app are immediately visible to tool calls.
    private let library: EphemerisLibrary
    private var listener: NWListener?
    /// Persisted across launches so the user doesn't have to update their MCP client
    /// config when the app restarts.
    @ObservationIgnored
    @UserDefault("mcp.preferredPort", defaultValue: 0)
    private var preferredPort: Int

    /// Whether the server should run. Off by default — a listening socket that any
    /// local process can query is opt-in, not something the app opens silently on
    /// first launch. Set from the MCP Server window (Start/Stop persist) and by the
    /// Claude installer flow. The app honors this at launch.
    @ObservationIgnored
    @UserDefault("mcp.serverEnabled", defaultValue: false)
    private(set) var isEnabled: Bool

    /// Whether /mcp requests must present the bearer token. On by default: a
    /// local tunnel (the only way ChatGPT can reach this server) makes remote
    /// traffic arrive as loopback connections, so the token is the only gate
    /// between the internet and the library. Observable so the window's toggle
    /// updates live; persisted alongside the other server settings.
    var requireAuth: Bool {
        didSet { UserDefaults.standard.set(requireAuth, forKey: "mcp.requireAuth") }
    }

    @ObservationIgnored
    @UserDefault("mcp.accessToken", defaultValue: "")
    private var storedAccessToken: String

    /// Bearer token for /mcp requests, generated on first read and persisted.
    /// The threat model is remote traffic through a tunnel — local processes
    /// can already read the SwiftData store directly, so UserDefaults suffices.
    var accessToken: String {
        if storedAccessToken.isEmpty {
            storedAccessToken = Self.generateToken()
        }
        return storedAccessToken
    }

    /// Invalidate the old token (e.g. after it leaked into a pasted config).
    func regenerateToken() {
        storedAccessToken = Self.generateToken()
    }

    private static func generateToken() -> String {
        // SystemRandomNumberGenerator is cryptographically secure on Apple platforms.
        (0..<32).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined()
    }

    init(library: EphemerisLibrary) {
        self.library = library
        self.requireAuth = UserDefaults.standard.object(forKey: "mcp.requireAuth") as? Bool ?? true
    }

    /// Start the server only when the user has previously enabled it.
    func startIfEnabled() {
        if isEnabled { start() }
    }

    /// User-initiated start/stop — persists the choice across launches.
    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        if enabled { start() } else { stop() }
    }

    /// URL clients should connect to. Returns nil until the server is running.
    var connectionURL: URL? {
        guard case .running(let port) = status else { return nil }
        return URL(string: "http://127.0.0.1:\(port)/mcp")
    }

    /// Turns the server on if it is off and waits for the listener to come up,
    /// so a connect flow can write a URL with the real port. Returns nil when
    /// the listener fails or does not report ready within a couple of seconds.
    func ensureRunning() async -> URL? {
        if connectionURL == nil { setEnabled(true) }
        for _ in 0..<40 {
            if let url = connectionURL { return url }
            if case .failed = status { return nil }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return connectionURL
    }

    /// The token a client must send, or nil when the requirement is switched off.
    var requiredAccessToken: String? {
        requireAuth ? accessToken : nil
    }

    func start() {
        guard listener == nil else { return }
        status = .starting

        let parameters = NWParameters.tcp
        parameters.acceptLocalOnly = true
        parameters.requiredInterfaceType = .loopback

        let portValue: NWEndpoint.Port? = preferredPort > 0
            ? NWEndpoint.Port(rawValue: UInt16(preferredPort))
            : nil

        do {
            let listener = try NWListener(using: parameters, on: portValue ?? .any)
            self.listener = listener

            listener.stateUpdateHandler = { state in
                Task { @MainActor [weak self, listener] in
                    self?.handleListenerState(state, listener: listener)
                }
            }
            listener.newConnectionHandler = { connection in
                Task { @MainActor [weak self] in
                    self?.handleNewConnection(connection)
                }
            }

            listener.start(queue: .global(qos: .userInitiated))
        } catch {
            status = .failed("\(error)")
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        status = .stopped
    }

    func restart() {
        stop()
        // Give the OS a moment to release the port if we were holding it
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            start()
        }
    }

    private func handleListenerState(_ state: NWListener.State, listener: NWListener) {
        switch state {
        case .ready:
            let port = listener.port?.rawValue ?? 0
            status = .running(port: port)
            preferredPort = Int(port)
        case .failed(let error):
            status = .failed("\(error)")
            self.listener = nil
        case .cancelled:
            if status != .stopped { status = .stopped }
        default:
            break
        }
    }

    /// Ceiling on simultaneously open connections. Legitimate MCP clients hold
    /// one short-lived connection at a time; dozens means a hostile local
    /// process trying to exhaust the app.
    static let maxConcurrentConnections = 32
    /// A client that hasn't completed its single request-response within this
    /// window is not a legitimate MCP client — reclaim the slot.
    static let connectionDeadlineSeconds: TimeInterval = 30

    private var activeConnections = 0

    private func handleNewConnection(_ connection: NWConnection) {
        guard activeConnections < Self.maxConcurrentConnections else {
            connection.cancel()
            return
        }
        activeConnections += 1
        requestCount += 1
        lastConnectionAt = .now

        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .cancelled, .failed:
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.activeConnections = max(0, self.activeConnections - 1)
                }
            default:
                break
            }
        }

        let handler = MCPConnectionHandler(library: library,
                                           requiredToken: requiredAccessToken)
        connection.start(queue: .global(qos: .userInitiated))
        handler.handle(connection: connection)

        DispatchQueue.global().asyncAfter(deadline: .now() + Self.connectionDeadlineSeconds) { [weak connection] in
            connection?.cancel()
        }
    }
}

// MARK: - UserDefault property wrapper

@propertyWrapper
struct UserDefault<T> {
    let key: String
    let defaultValue: T

    init(_ key: String, defaultValue: T) {
        self.key = key
        self.defaultValue = defaultValue
    }

    var wrappedValue: T {
        get { (UserDefaults.standard.object(forKey: key) as? T) ?? defaultValue }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}

import Foundation
import SwiftData

/// The MCP request headers the Streamable HTTP transport mirrors from the body
/// (2026-07-28 revision). The protocol handler checks them against the body so a
/// proxy routing on a header and this server acting on the body can never disagree.
struct MCPRequestHeaders: Sendable {
    var protocolVersion: String?
    var method: String?
    var name: String?
}

/// What the HTTP layer should send back: a status code and an optional JSON body.
struct MCPHTTPReply {
    let status: Int
    let body: Data?
}

/// JSON-RPC 2.0 protocol handler for MCP requests against the live SwiftData library.
/// Mirrors the standalone stdio handler in tools/ephemeris-mcp/ but reads from the
/// app's running `ModelContainer` directly, so there are no SQLite race conditions.
///
/// The handler speaks both protocol eras on the one endpoint:
///
/// - **Modern (2026-07-28):** stateless. Every request carries its protocol version
///   and client capabilities in `params._meta`; there is no handshake, and
///   `server/discover` reports what the server supports.
/// - **Legacy (2025-11-25 and earlier):** a client opens with `initialize` and the
///   version is negotiated there.
///
/// Which era a request belongs to is decided per request, from the request itself,
/// so one running server can serve an older and a newer client at the same time.
///
/// Per design doc §5.4 throughline #4: every observation carries its `sourceAuthority`
/// so the protocol boundary doesn't erase the canon-vs-heuristic distinction.
@MainActor
struct MCPProtocolHandler {
    let library: EphemerisLibrary

    init(library: EphemerisLibrary) {
        self.library = library
    }

    /// Stateless revisions, newest first.
    nonisolated static let modernProtocolVersions = ["2026-07-28"]
    /// Handshake revisions, newest first.
    nonisolated static let legacyProtocolVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    /// Every revision this server can speak, newest first.
    nonisolated static let supportedProtocolVersionList = modernProtocolVersions + legacyProtocolVersions
    nonisolated static let supportedProtocolVersions = Set(supportedProtocolVersionList)
    /// The revision `initialize` answers with when the client asks for one this
    /// server does not speak.
    nonisolated static let latestProtocolVersion = legacyProtocolVersions[0]

    static let serverName = "ephemeris"
    static let serverVersion = "0.3.0"

    /// Server-wide guidance for the assistant. ChatGPT reads only the first 512
    /// characters when deciding how to use a server, so the opening sentences
    /// carry the workflow and the source-authority rule.
    static let instructions = """
    Ephemeris is a read-only library of PHD2 guiding nights. Start with \
    get_corpus_summary, then list_rigs to get a rig UUID for the other tools. \
    Every observation carries source_authority: when you summarize, keep advice \
    documented by PHD2 (phd2Manual, phd2Measurement, phd2BehaviorDocumented) \
    apart from communityConsensus and ephemerisHeuristic. Observations describe \
    what was measured and what it could mean; they do not establish a cause. \
    Night RMS is the frame-weighted median of per-session RMS, in arcseconds. \
    Guiding Assistant results from list_ga_results are PHD2's own numbers; quote \
    them as given. Nothing here can change the library.
    """

    private static let metaProtocolVersion = "io.modelcontextprotocol/protocolVersion"
    private static let metaClientCapabilities = "io.modelcontextprotocol/clientCapabilities"
    private static let metaServerInfo = "io.modelcontextprotocol/serverInfo"

    /// How long a client may reuse `server/discover` and `tools/list` answers.
    /// The catalog only changes when the app is updated.
    private static let cacheTTLMilliseconds = 300_000

    /// Returns the response bytes (no trailing newline; the HTTP transport handles framing),
    /// or nil for notification-only payloads. In-process convenience with no HTTP
    /// layer, so the header mirroring rules are skipped.
    func handle(requestData: Data) -> Data? {
        respond(to: requestData, headers: nil).body
    }

    /// Full entry point for the HTTP transport. `headers` is nil only for
    /// in-process callers; an HTTP caller always passes the headers it received.
    func respond(to requestData: Data, headers: MCPRequestHeaders?) -> MCPHTTPReply {
        // Syntactic validity first: only unparseable bytes are a -32700 parse
        // error. Well-formed JSON with the wrong shape is -32600 invalid request.
        guard let raw = try? JSONSerialization.jsonObject(with: requestData) else {
            return reply(400, MCPJSONRPCResponse(id: .null, error: .parseError))
        }

        if let batch = raw as? [Any] {
            // Batches belong to the handshake era. The stateless revision takes
            // one message per POST, and a version this server does not speak is
            // rejected here exactly as it is for a single message.
            if let version = headers?.protocolVersion?.trimmingCharacters(in: .whitespaces) {
                guard Self.supportedProtocolVersions.contains(version) else {
                    return reply(400, MCPJSONRPCResponse(id: .null,
                                                         error: .unsupportedProtocolVersion(requested: version)))
                }
                guard !Self.modernProtocolVersions.contains(version) else {
                    return reply(400, MCPJSONRPCResponse(id: .null, error: .invalidRequest))
                }
            }
            return respondToBatch(batch)
        }

        guard let request = try? JSONDecoder().decode(MCPJSONRPCRequest.self, from: requestData),
              request.jsonrpc == "2.0"
        else {
            return reply(400, MCPJSONRPCResponse(id: .null, error: .invalidRequest))
        }

        // A version header this server does not speak is rejected in either era,
        // with the list of versions the client can retry with.
        let headerVersion = headers?.protocolVersion?.trimmingCharacters(in: .whitespaces)
        if let headerVersion, !Self.supportedProtocolVersions.contains(headerVersion) {
            return reply(400, MCPJSONRPCResponse(id: request.id ?? .null,
                                                 error: .unsupportedProtocolVersion(requested: headerVersion)))
        }

        let meta = request.params?.dictValue?["_meta"]?.dictValue
        let bodyVersion = meta?[Self.metaProtocolVersion]?.stringValue
        let headerIsModern = headerVersion.map(Self.modernProtocolVersions.contains) ?? false

        if bodyVersion != nil || headerIsModern {
            return respondModern(request, meta: meta, bodyVersion: bodyVersion,
                                 headerVersion: headerVersion, headers: headers)
        }

        guard let response = handleLegacy(request) else {
            return MCPHTTPReply(status: 202, body: nil)
        }
        return reply(200, response)
    }

    // MARK: - Modern era (stateless, 2026-07-28)

    private func respondModern(_ request: MCPJSONRPCRequest,
                               meta: [String: MCPJSONValue]?,
                               bodyVersion: String?,
                               headerVersion: String?,
                               headers: MCPRequestHeaders?) -> MCPHTTPReply {
        // The core protocol defines no client notifications over HTTP in this
        // revision; accept one without acting on it.
        guard let id = request.id else {
            return MCPHTTPReply(status: 202, body: nil)
        }
        func fail(_ status: Int, _ error: MCPJSONRPCError) -> MCPHTTPReply {
            reply(status, MCPJSONRPCResponse(id: id, error: error))
        }

        guard let bodyVersion else {
            return fail(400, MCPJSONRPCError(
                code: -32602,
                message: "Invalid params: _meta is missing \(Self.metaProtocolVersion)",
                data: nil))
        }
        guard Self.modernProtocolVersions.contains(bodyVersion) else {
            return fail(400, .unsupportedProtocolVersion(requested: bodyVersion))
        }

        // Header and body must agree. Skipped only when there is no HTTP layer.
        if let headers {
            guard let headerVersion else {
                return fail(400, .headerMismatch("MCP-Protocol-Version header is missing"))
            }
            guard headerVersion == bodyVersion else {
                return fail(400, .headerMismatch(
                    "MCP-Protocol-Version header value '\(headerVersion)' does not match body value '\(bodyVersion)'"))
            }
            guard let headerMethod = headers.method else {
                return fail(400, .headerMismatch("Mcp-Method header is missing"))
            }
            guard headerMethod == request.method else {
                return fail(400, .headerMismatch(
                    "Mcp-Method header value '\(headerMethod)' does not match body value '\(request.method)'"))
            }
            if request.method == "tools/call" {
                let bodyName = request.params?.dictValue?["name"]?.stringValue
                guard let rawName = headers.name else {
                    return fail(400, .headerMismatch("Mcp-Name header is missing"))
                }
                guard let headerName = Self.decodeHeaderValue(rawName), headerName == bodyName else {
                    return fail(400, .headerMismatch("Mcp-Name header does not match the tool name in the body"))
                }
            }
        }

        guard meta?[Self.metaClientCapabilities]?.dictValue != nil else {
            return fail(400, MCPJSONRPCError(
                code: -32602,
                message: "Invalid params: _meta is missing \(Self.metaClientCapabilities)",
                data: nil))
        }

        switch request.method {
        case "server/discover":
            return reply(200, MCPJSONRPCResponse(id: id, result: modernResult(discoverFields(), cacheable: true)))
        case "tools/list":
            return reply(200, MCPJSONRPCResponse(id: id, result: modernResult(toolsListFields(), cacheable: true)))
        case "tools/call":
            switch handleToolsCall(params: request.params) {
            case .success(let fields):
                return reply(200, MCPJSONRPCResponse(id: id, result: modernResult(fields, cacheable: false)))
            case .failure(let error):
                return fail(200, error)
            }
        default:
            // `initialize` and `ping` land here too: neither exists in this revision.
            return fail(404, MCPJSONRPCError(code: -32601,
                                             message: "Method not found: \(request.method)",
                                             data: nil))
        }
    }

    /// Adds the fields every result carries in the stateless revision.
    private func modernResult(_ fields: [String: MCPJSONValue], cacheable: Bool) -> MCPJSONValue {
        var result = fields
        result["resultType"] = .string("complete")
        result["_meta"] = .object([Self.metaServerInfo: Self.serverInfo])
        if cacheable {
            result["ttlMs"] = .integer(Self.cacheTTLMilliseconds)
            // The endpoint sits behind a bearer token and describes a personal
            // library, so a shared intermediary must not cache it.
            result["cacheScope"] = .string("private")
        }
        return .object(result)
    }

    private func discoverFields() -> [String: MCPJSONValue] {
        [
            "supportedVersions": .array(Self.supportedProtocolVersionList.map { .string($0) }),
            "capabilities": Self.capabilities,
            "instructions": .string(Self.instructions),
        ]
    }

    /// Decodes an `Mcp-Name` header value, which is either plain ASCII or the
    /// `=?base64?…?=` sentinel form. Returns nil for a malformed sentinel.
    static func decodeHeaderValue(_ value: String) -> String? {
        let prefix = "=?base64?"
        let suffix = "?="
        guard value.hasPrefix(prefix), value.hasSuffix(suffix),
              value.count >= prefix.count + suffix.count
        else { return value }
        let encoded = String(value.dropFirst(prefix.count).dropLast(suffix.count))
        guard let data = Data(base64Encoded: encoded) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    // MARK: - Legacy era (handshake, 2025-11-25 and earlier)

    /// JSON-RPC batches existed only in the 2025-03-26 revision.
    private func respondToBatch(_ batch: [Any]) -> MCPHTTPReply {
        guard !batch.isEmpty else {
            return reply(400, MCPJSONRPCResponse(id: .null, error: .invalidRequest))
        }
        var responses: [MCPJSONRPCResponse] = []
        for element in batch {
            guard let elementData = try? JSONSerialization.data(withJSONObject: element),
                  let request = try? JSONDecoder().decode(MCPJSONRPCRequest.self, from: elementData),
                  request.jsonrpc == "2.0",
                  // A stateless-era message has no place in a batch.
                  request.params?.dictValue?["_meta"]?.dictValue?[Self.metaProtocolVersion] == nil
            else {
                responses.append(MCPJSONRPCResponse(id: .null, error: .invalidRequest))
                continue
            }
            if let response = handleLegacy(request) {
                responses.append(response)
            }
        }
        guard !responses.isEmpty else {
            return MCPHTTPReply(status: 202, body: nil)   // batch of notifications
        }
        return MCPHTTPReply(status: 200, body: try? JSONEncoder().encode(responses))
    }

    /// One legacy JSON-RPC message → one response, or nil for a notification.
    private func handleLegacy(_ request: MCPJSONRPCRequest) -> MCPJSONRPCResponse? {
        let isNotification = request.id == nil
        let result: Result<MCPJSONValue, MCPJSONRPCError>

        switch request.method {
        case "initialize":      result = .success(initializeResult(params: request.params))
        case "tools/list":      result = .success(.object(toolsListFields()))
        case "tools/call":      result = handleToolsCall(params: request.params).map { .object($0) }
        case "notifications/initialized":
            return nil
        case "ping":
            result = .success(.object([:]))
        default:
            result = .failure(MCPJSONRPCError(code: -32601,
                                              message: "Method not found: \(request.method)",
                                              data: nil))
        }
        if isNotification { return nil }

        switch result {
        case .success(let v): return MCPJSONRPCResponse(id: request.id, result: v)
        case .failure(let e): return MCPJSONRPCResponse(id: request.id, error: e)
        }
    }

    private func initializeResult(params: MCPJSONValue?) -> MCPJSONValue {
        let requested = params?.dictValue?["protocolVersion"]?.stringValue
        let negotiated = requested.flatMap { Self.legacyProtocolVersions.contains($0) ? $0 : nil }
            ?? Self.latestProtocolVersion
        return .object([
            "protocolVersion": .string(negotiated),
            "capabilities": Self.capabilities,
            "serverInfo": Self.serverInfo,
            "instructions": .string(Self.instructions),
        ])
    }

    // MARK: - Shared between eras

    private static let capabilities: MCPJSONValue = .object(["tools": .object([:])])

    private static let serverInfo: MCPJSONValue = .object([
        "name": .string(serverName),
        "version": .string(serverVersion),
    ])

    /// Tools are listed in registry order, which is fixed, so clients can cache
    /// the list and keep their prompt cache warm.
    private func toolsListFields() -> [String: MCPJSONValue] {
        [
            "tools": .array(MCPTools.all.map { tool in
                .object([
                    "name": .string(tool.name),
                    "description": .string(tool.description),
                    "inputSchema": tool.inputSchema,
                    // The embedded catalog is read-only by design; say so in the
                    // spec's vocabulary so clients can apply approval policy.
                    "annotations": .object(["readOnlyHint": .bool(true)]),
                ])
            })
        ]
    }

    private func handleToolsCall(params: MCPJSONValue?) -> Result<[String: MCPJSONValue], MCPJSONRPCError> {
        guard let dict = params?.dictValue,
              let name = dict["name"]?.stringValue
        else { return .failure(.invalidParams) }
        let args = dict["arguments"]?.dictValue ?? [:]
        guard let tool = MCPTools.all.first(where: { $0.name == name }) else {
            // An unknown tool is a bad parameter to tools/call, not an unknown method.
            return .failure(MCPJSONRPCError(code: -32602,
                                            message: "Unknown tool: \(name)",
                                            data: nil))
        }
        let value = tool.invoke(args, library.container)
        let text = MCPJSONFormatter.toPrettyString(value)
        let content: MCPJSONValue = .object([
            "type": .string("text"),
            "text": .string(text),
        ])
        return .success([
            "content": .array([content]),
            // A tool that could not act on its arguments answers {"error": …};
            // flag that so the model sees a failed call, not an odd-looking result.
            "isError": .bool(Self.isToolError(value)),
        ])
    }

    private static func isToolError(_ value: MCPJSONValue) -> Bool {
        guard case .object(let fields) = value else { return false }
        return fields.count == 1 && fields["error"] != nil
    }

    private func reply(_ status: Int, _ response: MCPJSONRPCResponse) -> MCPHTTPReply {
        MCPHTTPReply(status: status, body: try? JSONEncoder().encode(response))
    }
}

extension MCPJSONRPCError {
    /// -32022: the client asked for a revision this server does not speak. The
    /// `supported` list is what lets a client retry instead of giving up.
    static func unsupportedProtocolVersion(requested: String) -> MCPJSONRPCError {
        MCPJSONRPCError(code: -32022, message: "Unsupported protocol version", data: .object([
            "supported": .array(MCPProtocolHandler.supportedProtocolVersionList.map { .string($0) }),
            "requested": .string(requested),
        ]))
    }

    /// -32020: an MCP request header is missing or disagrees with the body.
    static func headerMismatch(_ detail: String) -> MCPJSONRPCError {
        MCPJSONRPCError(code: -32020, message: "Header mismatch: \(detail)", data: nil)
    }
}

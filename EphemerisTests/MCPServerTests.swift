import Testing
import Foundation
import SwiftData
@testable import Ephemeris

// MARK: - HTTP request parsing

@Suite("MCP HTTP request parsing")
struct MCPHTTPRequestParseTests {

    private let cap = MCPConnectionHandler.maxRequestBytes

    private func parse(_ raw: String) -> HTTPRequest.ParseOutcome {
        HTTPRequest.parse(Data(raw.utf8), maxBytes: cap)
    }

    private func request(_ outcome: HTTPRequest.ParseOutcome) -> HTTPRequest? {
        if case .request(let r) = outcome { return r }
        return nil
    }

    private func isInvalid(_ outcome: HTTPRequest.ParseOutcome) -> Bool {
        if case .invalid = outcome { return true }
        return false
    }

    private func isIncomplete(_ outcome: HTTPRequest.ParseOutcome) -> Bool {
        if case .incomplete = outcome { return true }
        return false
    }

    @Test func completePostParses() throws {
        let outcome = parse("POST /mcp HTTP/1.1\r\nHost: 127.0.0.1:8080\r\nContent-Length: 2\r\n\r\n{}")
        let req = try #require(request(outcome))
        #expect(req.method == "POST")
        #expect(req.path == "/mcp")
        #expect(req.headers["host"] == "127.0.0.1:8080")
        #expect(req.body == Data("{}".utf8))
    }

    @Test func missingContentLengthMeansEmptyBody() throws {
        let outcome = parse("GET /health HTTP/1.1\r\nHost: localhost\r\n\r\n")
        let req = try #require(request(outcome))
        #expect(req.body.isEmpty)
    }

    @Test func headersNotYetTerminatedIsIncomplete() {
        #expect(isIncomplete(parse("POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\n")))
    }

    @Test func partialBodyIsIncomplete() {
        #expect(isIncomplete(parse("POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: 10\r\n\r\n{}")))
    }

    /// Regression: a negative Content-Length previously produced an inverted
    /// subdata range and crashed the app. It must be rejected, not buffered.
    @Test func negativeContentLengthIsInvalid() {
        #expect(isInvalid(parse("POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: -5\r\n\r\n{}")))
    }

    @Test func nonNumericContentLengthIsInvalid() {
        #expect(isInvalid(parse("POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: banana\r\n\r\n{}")))
    }

    /// Regression: a huge declared Content-Length previously made the connection
    /// buffer without bound waiting for a body that never arrives.
    @Test func oversizedContentLengthIsInvalid() {
        let declared = cap + 1
        #expect(isInvalid(parse("POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: \(declared)\r\n\r\n")))
    }

    @Test func contentLengthAtCapBoundaryIsNotRejectedForSize() {
        // Headers + declared body fit exactly within the cap: parse should wait for
        // the body (incomplete), not reject it.
        let head = "POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: 100\r\n\r\n"
        let outcome = HTTPRequest.parse(Data(head.utf8), maxBytes: head.utf8.count + 100)
        #expect(isIncomplete(outcome))
    }

    @Test func garbageRequestLineIsInvalid() {
        #expect(isInvalid(parse("GARBAGE\r\n\r\n")))
    }

    /// The parser reads bodies by Content-Length only; a chunked request would
    /// be misread as empty-bodied, so it must be rejected outright.
    @Test func transferEncodingIsInvalid() {
        #expect(isInvalid(parse("POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\nTransfer-Encoding: chunked\r\n\r\n2\r\n{}\r\n0\r\n\r\n")))
    }
}

// MARK: - Content negotiation gates

@Suite("MCP HTTP content gates")
struct MCPContentGateTests {

    @Test func jsonContentTypeAccepted() {
        #expect(MCPConnectionHandler.isJSONContentType("application/json"))
        #expect(MCPConnectionHandler.isJSONContentType("application/json; charset=utf-8"))
        #expect(MCPConnectionHandler.isJSONContentType("Application/JSON"))
    }

    /// text/plain is the browser CSRF "simple request" content type — the
    /// whole reason the gate exists. Absent is also rejected: the spec
    /// requires clients to send Content-Type on POST.
    @Test func nonJSONContentTypeRejected() {
        #expect(!MCPConnectionHandler.isJSONContentType("text/plain"))
        #expect(!MCPConnectionHandler.isJSONContentType("text/plain;charset=UTF-8"))
        #expect(!MCPConnectionHandler.isJSONContentType(nil))
    }

    @Test func acceptHeaderPermissive() {
        #expect(MCPConnectionHandler.isAcceptableAccept(nil))
        #expect(MCPConnectionHandler.isAcceptableAccept("application/json, text/event-stream"))
        #expect(MCPConnectionHandler.isAcceptableAccept("*/*"))
        #expect(!MCPConnectionHandler.isAcceptableAccept("text/html"))
    }

    @Test func hostCheckIsCaseInsensitiveAndTolerant() {
        #expect(MCPConnectionHandler.isLoopbackHost("LOCALHOST"))
        #expect(MCPConnectionHandler.isLoopbackHost("localhost."))
        #expect(!MCPConnectionHandler.isLoopbackHost("localhost.evil.com"))
    }

    @Test func bearerAuthorization() {
        // No token configured → open.
        #expect(MCPConnectionHandler.isAuthorized(nil, requiredToken: nil))
        // Token configured → exact bearer match only.
        #expect(MCPConnectionHandler.isAuthorized("Bearer abc123", requiredToken: "abc123"))
        #expect(MCPConnectionHandler.isAuthorized("bearer abc123", requiredToken: "abc123"))
        #expect(!MCPConnectionHandler.isAuthorized(nil, requiredToken: "abc123"))
        #expect(!MCPConnectionHandler.isAuthorized("Bearer wrong", requiredToken: "abc123"))
        #expect(!MCPConnectionHandler.isAuthorized("Basic abc123", requiredToken: "abc123"))
        #expect(!MCPConnectionHandler.isAuthorized("abc123", requiredToken: "abc123"))
    }
}

// MARK: - Loopback Host gate (DNS-rebinding defense)

@Suite("MCP loopback host check")
struct MCPLoopbackHostTests {

    @Test(arguments: [
        "127.0.0.1",
        "127.0.0.1:8080",
        "localhost",
        "localhost:12345",
        "[::1]:9000",
    ])
    func loopbackHostsAccepted(header: String) {
        #expect(MCPConnectionHandler.isLoopbackHost(header))
    }

    @Test(arguments: [
        "evil.example.com",
        "evil.example.com:80",
        "192.168.1.20:8080",
        "[2001:db8::1]:80",
        "127.0.0.1.evil.com",
        "",
    ])
    func nonLoopbackHostsRejected(header: String) {
        #expect(!MCPConnectionHandler.isLoopbackHost(header))
    }

    @Test func missingHostRejected() {
        #expect(!MCPConnectionHandler.isLoopbackHost(nil))
    }
}

// MARK: - JSON-RPC protocol handler

@Suite("MCP protocol handler")
@MainActor
struct MCPProtocolHandlerTests {

    private func makeHandler() throws -> MCPProtocolHandler {
        MCPProtocolHandler(library: try EphemerisLibrary(inMemory: true))
    }

    private func call(_ handler: MCPProtocolHandler, _ json: String) throws -> [String: Any]? {
        guard let data = handler.handle(requestData: Data(json.utf8)) else { return nil }
        return try JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    @Test func initializeReturnsServerInfo() throws {
        let handler = try makeHandler()
        let response = try #require(try call(handler, #"{"jsonrpc":"2.0","id":1,"method":"initialize"}"#))
        let result = try #require(response["result"] as? [String: Any])
        let serverInfo = try #require(result["serverInfo"] as? [String: Any])
        #expect(serverInfo["name"] as? String == "ephemeris")
    }

    /// Version negotiation: echo a supported requested version; answer with the
    /// latest for unsupported or absent ones.
    @Test func initializeNegotiatesProtocolVersion() throws {
        let handler = try makeHandler()

        let echoed = try #require(try call(handler,
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05"}}"#))
        let echoedResult = try #require(echoed["result"] as? [String: Any])
        #expect(echoedResult["protocolVersion"] as? String == "2024-11-05")

        let fallback = try #require(try call(handler,
            #"{"jsonrpc":"2.0","id":2,"method":"initialize","params":{"protocolVersion":"2099-01-01"}}"#))
        let fallbackResult = try #require(fallback["result"] as? [String: Any])
        #expect(fallbackResult["protocolVersion"] as? String == MCPProtocolHandler.latestProtocolVersion)
    }

    /// Valid JSON with the wrong JSON-RPC shape is -32600 Invalid Request, not
    /// -32700 Parse Error — the two were previously conflated.
    @Test func wrongShapeIsInvalidRequestNotParseError() throws {
        let handler = try makeHandler()
        let noMethod = try #require(try call(handler, #"{"jsonrpc":"2.0","id":1}"#))
        #expect((noMethod["error"] as? [String: Any])?["code"] as? Int == -32600)

        let wrongVersion = try #require(try call(handler, #"{"jsonrpc":"1.0","id":1,"method":"ping"}"#))
        #expect((wrongVersion["error"] as? [String: Any])?["code"] as? Int == -32600)
    }

    /// 2025-03-26 batch: an array of requests gets an array of responses;
    /// an all-notifications batch gets no body.
    @Test func batchRequestsReturnBatchResponses() throws {
        let handler = try makeHandler()
        let data = try #require(handler.handle(requestData: Data(
            #"[{"jsonrpc":"2.0","id":1,"method":"ping"},{"jsonrpc":"2.0","id":2,"method":"ping"}]"#.utf8)))
        let responses = try #require(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        #expect(responses.count == 2)

        let silent = handler.handle(requestData: Data(
            #"[{"jsonrpc":"2.0","method":"notifications/initialized"}]"#.utf8))
        #expect(silent == nil)
    }

    /// Every embedded tool is read-only and must say so in spec vocabulary.
    @Test func toolsListCarriesReadOnlyAnnotations() throws {
        let handler = try makeHandler()
        let response = try #require(try call(handler, #"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#))
        let result = try #require(response["result"] as? [String: Any])
        let tools = try #require(result["tools"] as? [[String: Any]])
        for tool in tools {
            let annotations = try #require(tool["annotations"] as? [String: Any])
            #expect(annotations["readOnlyHint"] as? Bool == true)
        }
    }

    /// Parity tripwire: the standalone helper pins the same thirteen names in
    /// tools/ephemeris-mcp (CatalogTests.catalogMatchesTheEmbeddedServer), so a
    /// client sees one catalog on either transport. search/fetch are
    /// embedded-only by design: they are ChatGPT's retrieval contract, and
    /// ChatGPT never launches the stdio helper.
    @Test func toolsListReturnsFullCatalog() throws {
        let handler = try makeHandler()
        let response = try #require(try call(handler, #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#))
        let result = try #require(response["result"] as? [String: Any])
        let tools = try #require(result["tools"] as? [[String: Any]])
        let names = Set(tools.compactMap { $0["name"] as? String })
        #expect(names == ["list_rigs", "get_rig", "list_nights", "get_night",
                          "list_sessions", "list_observations", "get_observation",
                          "list_annotations", "list_ga_results", "list_targets",
                          "get_help_topic", "get_aggregate_stats", "get_corpus_summary",
                          "search", "fetch"])
        // Order is part of the contract: clients cache the list.
        #expect(tools.first?["name"] as? String == "get_corpus_summary")
    }

    @Test func searchRequiresQueryAndFetchValidatesIds() throws {
        let handler = try makeHandler()
        let missing = try #require(try call(
            handler,
            #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"search","arguments":{}}}"#))
        let missingResult = try #require(missing["result"] as? [String: Any])
        let missingContent = try #require(missingResult["content"] as? [[String: Any]])
        #expect((missingContent.first?["text"] as? String)?.contains("missing query") == true)

        let badID = try #require(try call(
            handler,
            #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"fetch","arguments":{"id":"bogus"}}}"#))
        let badIDResult = try #require(badID["result"] as? [String: Any])
        let badIDContent = try #require(badIDResult["content"] as? [[String: Any]])
        #expect((badIDContent.first?["text"] as? String)?.contains("invalid id") == true)
    }

    @Test func searchOnEmptyLibraryReturnsEmptyResults() throws {
        let handler = try makeHandler()
        let response = try #require(try call(
            handler,
            #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"search","arguments":{"query":"anything"}}}"#))
        let result = try #require(response["result"] as? [String: Any])
        let content = try #require(result["content"] as? [[String: Any]])
        let text = try #require(content.first?["text"] as? String)
        #expect(text.contains("\"results\""))
    }

    /// The embedded catalog is read-only by design; see the helper-side
    /// CatalogTests for the same invariant on the stdio server.
    @Test func embeddedCatalogIsStrictlyReadOnly() {
        #expect(!MCPTools.all.contains { $0.name == "add_annotation" })
        let writeVerbs = ["add", "create", "write", "update", "delete", "remove", "set_"]
        for tool in MCPTools.all {
            for verb in writeVerbs {
                #expect(!tool.name.hasPrefix(verb),
                        "tool \(tool.name) looks like a write tool in a read-only catalog")
            }
        }
    }

    @Test func unknownMethodReturnsMethodNotFound() throws {
        let handler = try makeHandler()
        let response = try #require(try call(handler, #"{"jsonrpc":"2.0","id":3,"method":"bogus/method"}"#))
        let error = try #require(response["error"] as? [String: Any])
        #expect(error["code"] as? Int == -32601)
    }

    @Test func malformedJSONReturnsParseError() throws {
        let handler = try makeHandler()
        let response = try #require(try call(handler, "not json at all"))
        let error = try #require(response["error"] as? [String: Any])
        #expect(error["code"] as? Int == -32700)
    }

    @Test func notificationReturnsNoBody() throws {
        let handler = try makeHandler()
        let data = handler.handle(requestData: Data(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#.utf8))
        #expect(data == nil)
    }

    @Test func unknownToolReturnsError() throws {
        let handler = try makeHandler()
        let response = try #require(try call(
            handler,
            #"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"delete_everything","arguments":{}}}"#))
        let error = try #require(response["error"] as? [String: Any])
        #expect(error["code"] as? Int == -32602)
    }

    @Test func listRigsSucceedsOnEmptyLibrary() throws {
        let handler = try makeHandler()
        let response = try #require(try call(
            handler,
            #"{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"list_rigs","arguments":{}}}"#))
        let result = try #require(response["result"] as? [String: Any])
        #expect(result["isError"] as? Bool == false)
        let content = try #require(result["content"] as? [[String: Any]])
        #expect(content.first?["type"] as? String == "text")
    }

    /// A tool that rejects its arguments reports a failed call, and a supplied
    /// but unparseable id never widens the query to the whole library.
    @Test func toolArgumentErrorsAreFlagged() throws {
        let handler = try makeHandler()
        for (tool, arguments) in [("search", "{}"),
                                  ("get_rig", #"{"rig_id":"nope"}"#),
                                  ("list_sessions", #"{"night_id":"nope"}"#),
                                  ("list_sessions", #"{"night_id":42}"#),
                                  ("list_targets", #"{"rig_id":{"a":1}}"#),
                                  ("list_ga_results", #"{"rig_id":"nope"}"#),
                                  ("get_help_topic", #"{"topic_id":"no-such-topic"}"#)] {
            let response = try #require(try call(
                handler,
                #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"\#(tool)","arguments":\#(arguments)}}"#))
            let result = try #require(response["result"] as? [String: Any])
            #expect(result["isError"] as? Bool == true, "\(tool) should flag its error")
        }
    }

    @Test func detailToolsSucceedOnEmptyLibrary() throws {
        let handler = try makeHandler()
        for tool in ["list_sessions", "list_annotations", "list_ga_results", "list_targets"] {
            let response = try #require(try call(
                handler,
                #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"\#(tool)","arguments":{}}}"#))
            let result = try #require(response["result"] as? [String: Any])
            #expect(result["isError"] as? Bool == false)
            let content = try #require(result["content"] as? [[String: Any]])
            let text = try #require(content.first?["text"] as? String)
            let rows = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [Any])
            #expect(rows.isEmpty)
        }
    }

    @Test func helpTopicReturnsTitleAndSummary() throws {
        let handler = try makeHandler()
        let response = try #require(try call(
            handler,
            #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"get_help_topic","arguments":{"topic_id":"guiding-assistant"}}}"#))
        let result = try #require(response["result"] as? [String: Any])
        let content = try #require(result["content"] as? [[String: Any]])
        let text = try #require(content.first?["text"] as? String)
        #expect(text.contains("The Guiding Assistant"))
        // Every topic the app knows has a summary to return.
        #expect(MCPHelpSummaries.byTopicID.count == 21)
        #expect(MCPHelpSummaries.byTopicID.keys.allSatisfy { HelpTopic(rawValue: $0) != nil })
    }

    @Test func initializeCarriesInstructions() throws {
        let handler = try makeHandler()
        let response = try #require(try call(handler, #"{"jsonrpc":"2.0","id":1,"method":"initialize"}"#))
        let result = try #require(response["result"] as? [String: Any])
        #expect((result["instructions"] as? String)?.contains("source_authority") == true)
        // ChatGPT reads only the first 512 characters; the rule must fit there.
        let opening = String(MCPProtocolHandler.instructions.prefix(512))
        #expect(opening.contains("get_corpus_summary"))
        #expect(opening.contains("source_authority"))
    }
}

// MARK: - Stateless revision (2026-07-28)

@Suite("MCP stateless protocol")
@MainActor
struct MCPStatelessProtocolTests {

    private static let meta = #""_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}}"#

    private func makeHandler() throws -> MCPProtocolHandler {
        MCPProtocolHandler(library: try EphemerisLibrary(inMemory: true))
    }

    private func send(_ handler: MCPProtocolHandler, _ json: String,
                      headers: MCPRequestHeaders?) throws -> (status: Int, json: [String: Any]) {
        let reply = handler.respond(to: Data(json.utf8), headers: headers)
        let body = try #require(reply.body)
        let object = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        return (reply.status, object)
    }

    private func headers(_ method: String, name: String? = nil, version: String? = "2026-07-28") -> MCPRequestHeaders {
        MCPRequestHeaders(protocolVersion: version, method: method, name: name)
    }

    @Test func discoverNeedsNoHandshake() throws {
        let handler = try makeHandler()
        let (status, response) = try send(
            handler,
            #"{"jsonrpc":"2.0","id":"d1","method":"server/discover","params":{\#(Self.meta)}}"#,
            headers: headers("server/discover"))
        #expect(status == 200)
        let result = try #require(response["result"] as? [String: Any])
        #expect(result["resultType"] as? String == "complete")
        #expect((result["supportedVersions"] as? [String])?.first == "2026-07-28")
        #expect((result["supportedVersions"] as? [String])?.contains("2025-06-18") == true)
        #expect(result["cacheScope"] as? String == "private")
        #expect(result["ttlMs"] as? Int != nil)
        #expect((result["capabilities"] as? [String: Any])?["tools"] != nil)
        let meta = try #require(result["_meta"] as? [String: Any])
        let serverInfo = try #require(meta["io.modelcontextprotocol/serverInfo"] as? [String: Any])
        #expect(serverInfo["name"] as? String == "ephemeris")
    }

    @Test func toolsListAndCallWorkWithoutInitialize() throws {
        let handler = try makeHandler()
        let (listStatus, list) = try send(
            handler,
            #"{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{\#(Self.meta)}}"#,
            headers: headers("tools/list"))
        #expect(listStatus == 200)
        let listResult = try #require(list["result"] as? [String: Any])
        #expect((listResult["tools"] as? [[String: Any]])?.count == MCPTools.all.count)
        #expect(listResult["resultType"] as? String == "complete")
        #expect(listResult["cacheScope"] as? String == "private")

        let (callStatus, call) = try send(
            handler,
            #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"list_rigs","arguments":{},\#(Self.meta)}}"#,
            headers: headers("tools/call", name: "list_rigs"))
        #expect(callStatus == 200)
        let callResult = try #require(call["result"] as? [String: Any])
        #expect(callResult["resultType"] as? String == "complete")
        #expect(callResult["isError"] as? Bool == false)
        #expect(callResult["ttlMs"] == nil)   // tool results are not cacheable
    }

    @Test func unsupportedVersionListsWhatIsSupported() throws {
        let handler = try makeHandler()
        let body = #"{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2099-01-01","io.modelcontextprotocol/clientCapabilities":{}}}}"#
        let (status, response) = try send(handler, body, headers: headers("tools/list", version: "2099-01-01"))
        #expect(status == 400)
        let error = try #require(response["error"] as? [String: Any])
        #expect(error["code"] as? Int == -32022)
        let data = try #require(error["data"] as? [String: Any])
        #expect(data["requested"] as? String == "2099-01-01")
        #expect((data["supported"] as? [String])?.contains("2026-07-28") == true)
    }

    @Test func headerAndBodyMustAgree() throws {
        let handler = try makeHandler()
        let call = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"list_rigs","arguments":{},\#(Self.meta)}}"#

        for bad in [headers("tools/list", name: "list_rigs"),          // wrong method
                    headers("tools/call", name: "list_nights"),        // wrong tool
                    headers("tools/call"),                             // tool header missing
                    headers("tools/call", name: "list_rigs", version: "2025-06-18"),
                    MCPRequestHeaders(protocolVersion: "2026-07-28", method: nil, name: "list_rigs")] {
            let (status, response) = try send(handler, call, headers: bad)
            #expect(status == 400)
            #expect((response["error"] as? [String: Any])?["code"] as? Int == -32020)
        }

        // The base64 sentinel form of the tool name is decoded before comparing.
        let encoded = "=?base64?" + Data("list_rigs".utf8).base64EncodedString() + "?="
        let (status, _) = try send(handler, call, headers: headers("tools/call", name: encoded))
        #expect(status == 200)
    }

    @Test func missingClientCapabilitiesIsInvalidParams() throws {
        let handler = try makeHandler()
        let body = #"{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28"}}}"#
        let (status, response) = try send(handler, body, headers: headers("tools/list"))
        #expect(status == 400)
        #expect((response["error"] as? [String: Any])?["code"] as? Int == -32602)
    }

    /// Neither `initialize` nor `ping` exists in the stateless revision; an
    /// unknown method is HTTP 404 with a JSON-RPC body, which is what tells a
    /// client this is a current server and not a missing endpoint.
    @Test func unknownMethodIs404WithJSONRPCError() throws {
        let handler = try makeHandler()
        let (status, response) = try send(
            handler,
            #"{"jsonrpc":"2.0","id":1,"method":"ping","params":{\#(Self.meta)}}"#,
            headers: headers("ping"))
        #expect(status == 404)
        #expect((response["error"] as? [String: Any])?["code"] as? Int == -32601)
    }

    /// A batch cannot be used to slip past the version and header checks.
    @Test func batchesAreLegacyOnly() throws {
        let handler = try makeHandler()
        let batch = #"[{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"list_rigs","arguments":{}}}]"#
        let modern = handler.respond(to: Data(batch.utf8), headers: headers("tools/list"))
        #expect(modern.status == 400)
        let unknown = handler.respond(to: Data(batch.utf8), headers: headers("tools/list", version: "1999-01-01"))
        #expect(unknown.status == 400)
        let legacy = handler.respond(to: Data(batch.utf8),
                                     headers: MCPRequestHeaders(protocolVersion: "2025-03-26", method: nil, name: nil))
        #expect(legacy.status == 200)
    }

    /// An older client on the same endpoint still gets the handshake.
    @Test func legacyClientIsServedAlongsideModern() throws {
        let handler = try makeHandler()
        let (status, response) = try send(
            handler,
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#,
            headers: MCPRequestHeaders(protocolVersion: nil, method: nil, name: nil))
        #expect(status == 200)
        let result = try #require(response["result"] as? [String: Any])
        #expect(result["protocolVersion"] as? String == "2025-06-18")
        #expect(result["resultType"] == nil)

        let (listStatus, list) = try send(
            handler,
            #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#,
            headers: MCPRequestHeaders(protocolVersion: "2025-06-18", method: nil, name: nil))
        #expect(listStatus == 200)
        #expect((list["result"] as? [String: Any])?["tools"] != nil)
    }

    @Test func unsupportedVersionHeaderIsRejectedForLegacyToo() throws {
        let handler = try makeHandler()
        let (status, response) = try send(
            handler,
            #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#,
            headers: MCPRequestHeaders(protocolVersion: "1999-01-01", method: nil, name: nil))
        #expect(status == 400)
        #expect((response["error"] as? [String: Any])?["code"] as? Int == -32022)
    }
}

// MARK: - Client config writers

@Suite("MCP client config")
struct MCPClientConfigTests {

    private let endpoint = MCPClientInstaller.Endpoint(
        url: URL(string: "http://127.0.0.1:51234/mcp")!, token: "abc123")
    private let openEndpoint = MCPClientInstaller.Endpoint(
        url: URL(string: "http://127.0.0.1:51234/mcp")!, token: nil)

    @Test func claudeCodeEntryIsTypedHTTPWithBearerHeader() throws {
        let entry = MCPClientConfig.httpEntry(for: endpoint)
        // Claude Code reads an entry with a url but no type as a stdio server.
        #expect(entry["type"] as? String == "http")
        #expect(entry["url"] as? String == "http://127.0.0.1:51234/mcp")
        #expect((entry["headers"] as? [String: String])?["Authorization"] == "Bearer abc123")
        #expect(MCPClientConfig.httpEntry(for: openEndpoint)["headers"] == nil)
    }

    @Test func jsonMergeKeepsOtherServersAndUnrelatedState() throws {
        let existing = Data(#"{"numStartups":7,"mcpServers":{"other":{"command":"x"},"ephemeris":{"command":"/old/helper"}}}"#.utf8)
        let merged = try MCPClientConfig.mergedJSON(existing: existing, entry: MCPClientConfig.httpEntry(for: endpoint))
        #expect(merged.hadEntry)
        let root = try #require(try JSONSerialization.jsonObject(with: merged.data) as? [String: Any])
        #expect(root["numStartups"] as? Int == 7)
        let servers = try #require(root["mcpServers"] as? [String: Any])
        #expect((servers["other"] as? [String: Any])?["command"] as? String == "x")
        let ours = try #require(servers["ephemeris"] as? [String: Any])
        #expect(ours["command"] == nil)   // the old stdio entry is replaced, not blended
        #expect(ours["type"] as? String == "http")

        let fresh = try MCPClientConfig.mergedJSON(existing: nil, entry: ["command": "/helper"])
        #expect(!fresh.hadEntry)
        #expect(throws: (any Error).self) {
            try MCPClientConfig.mergedJSON(existing: Data("[1,2]".utf8), entry: [:])
        }
    }

    @Test func tomlAppendsATableToAnExistingFile() throws {
        let existing = "model = \"gpt\"\n\n[tui]\nflag = true\n"
        let edited = try CodexConfigEditor.upsert(into: existing, endpoint: endpoint)
        #expect(!edited.replacedExisting)
        #expect(edited.text.hasPrefix(existing))
        #expect(edited.text.contains("[mcp_servers.ephemeris]\nurl = \"http://127.0.0.1:51234/mcp\"\nhttp_headers = { Authorization = \"Bearer abc123\" }\n"))

        let fromNothing = try CodexConfigEditor.upsert(into: "", endpoint: openEndpoint)
        #expect(fromNothing.text == "[mcp_servers.ephemeris]\nurl = \"http://127.0.0.1:51234/mcp\"\n")
    }

    /// Reconnecting rewrites only how the server is reached. The user's own
    /// settings under the same table, and every other table, survive.
    @Test func tomlUpdateKeepsTheUsersOtherSettings() throws {
        let existing = """
        [mcp_servers.other]
        command = "x"

        [mcp_servers.ephemeris]
        url = "http://127.0.0.1:1/mcp"
        http_headers = { Authorization = "Bearer old" }
        tool_timeout_sec = 90

        [mcp_servers.ephemeris.tools.search]
        approval_mode = "auto"

        [tui]
        flag = true
        """
        let edited = try CodexConfigEditor.upsert(into: existing, endpoint: endpoint)
        #expect(edited.replacedExisting)
        #expect(!edited.text.contains("Bearer old"))
        #expect(!edited.text.contains("127.0.0.1:1/mcp"))
        #expect(edited.text.contains("url = \"http://127.0.0.1:51234/mcp\""))
        #expect(edited.text.contains("tool_timeout_sec = 90"))
        #expect(edited.text.contains("[mcp_servers.ephemeris.tools.search]\napproval_mode = \"auto\""))
        #expect(edited.text.contains("[mcp_servers.other]\ncommand = \"x\""))
        #expect(edited.text.contains("[tui]\nflag = true"))
        // Running it again changes nothing.
        #expect(try CodexConfigEditor.upsert(into: edited.text, endpoint: endpoint).text == edited.text)
    }

    @Test func tomlReplacesAStdioEntryIncludingMultiLineValues() throws {
        let existing = """
        [mcp_servers.ephemeris]
        command = "/old/helper"
        args = [
          "--flag",
          "value",
        ]
        enabled = true

        [mcp_servers.ephemeris.env]
        KEY = "v"
        """
        let edited = try CodexConfigEditor.upsert(into: existing, endpoint: endpoint)
        #expect(!edited.text.contains("command"))
        #expect(!edited.text.contains("--flag"))
        #expect(!edited.text.contains("KEY"))
        #expect(edited.text.contains("enabled = true"))
        #expect(edited.text.contains("url = "))
    }

    @Test func tomlRefusesLayoutsItCannotEditSafely() {
        for layout in ["mcp_servers.ephemeris.url = \"x\"\n",
                       "[mcp_servers]\nephemeris = { url = \"x\" }\n",
                       "[mcp_servers.ephemeris]\nurl = \"a\"\n[mcp_servers.ephemeris]\nurl = \"b\"\n"] {
            #expect(throws: (any Error).self) {
                try CodexConfigEditor.upsert(into: layout, endpoint: endpoint)
            }
        }
    }

    @Test func tomlKeepsCRLFAndFindsTheExistingTable() throws {
        let existing = "[mcp_servers.ephemeris]\r\nurl = \"http://old/mcp\"\r\nenabled = true\r\n"
        let edited = try CodexConfigEditor.upsert(into: existing, endpoint: endpoint)
        #expect(edited.replacedExisting)
        #expect(edited.text.components(separatedBy: "[mcp_servers.ephemeris]").count == 2)
        #expect(!edited.text.contains("http://old/mcp"))
        #expect(edited.text.replacingOccurrences(of: "\r\n", with: "").contains("\n") == false)

        let appended = try CodexConfigEditor.upsert(into: "model = \"x\"\r\n", endpoint: openEndpoint)
        #expect(appended.text == "model = \"x\"\r\n\r\n[mcp_servers.ephemeris]\r\nurl = \"http://127.0.0.1:51234/mcp\"\r\n")
    }

    /// A prompt that quotes a config example is text, not configuration.
    @Test func tomlIgnoresTableHeadersInsideMultiLineStrings() throws {
        let existing = "developer_instructions = \"\"\"\nExample:\n[mcp_servers.ephemeris]\nurl = \"x\"\n\"\"\"\n"
        let edited = try CodexConfigEditor.upsert(into: existing, endpoint: endpoint)
        #expect(!edited.replacedExisting)
        #expect(edited.text.hasPrefix(existing))
        #expect(edited.text.components(separatedBy: "Bearer abc123").count == 2)

        let multiLineCommand = "[mcp_servers.ephemeris]\ncommand = \"\"\"\n/old/helper\n\"\"\"\nenabled = true\n"
        let replaced = try CodexConfigEditor.upsert(into: multiLineCommand, endpoint: endpoint)
        #expect(!replaced.text.contains("/old/helper"))
        #expect(!replaced.text.contains("\"\"\""))
        #expect(replaced.text.contains("enabled = true"))
    }

    @Test func tomlReplacesDottedHeaderKeysAndFindsQuotedTableNames() throws {
        let dotted = "[mcp_servers.ephemeris]\nurl = \"a\"\nhttp_headers.Authorization = \"Bearer old\"\n"
        let edited = try CodexConfigEditor.upsert(into: dotted, endpoint: endpoint)
        #expect(!edited.text.contains("Bearer old"))

        let quoted = "[mcp_servers.\"ephemeris\"]\nurl = \"a\"\n"
        let quotedEdit = try CodexConfigEditor.upsert(into: quoted, endpoint: endpoint)
        #expect(quotedEdit.replacedExisting)
        #expect(!quotedEdit.text.contains("[mcp_servers.ephemeris]"))
    }

    /// A different server whose name merely starts the same way is not ours.
    @Test func tomlLeavesSimilarlyNamedServersAlone() throws {
        let existing = "mcp_servers.ephemeris_backup.url = \"http://other/mcp\"\n"
        let edited = try CodexConfigEditor.upsert(into: existing, endpoint: endpoint)
        #expect(edited.text.hasPrefix(existing))
        #expect(edited.text.contains("[mcp_servers.ephemeris]"))
    }

    @Test func claudeCodeCommandCarriesTheToken() {
        #expect(MCPClientConfig.claudeCodeCommand(for: endpoint)
                == #"claude mcp add --transport http --scope user ephemeris http://127.0.0.1:51234/mcp --header "Authorization: Bearer abc123""#)
        #expect(!MCPClientConfig.claudeCodeCommand(for: openEndpoint).contains("--header"))
    }
}

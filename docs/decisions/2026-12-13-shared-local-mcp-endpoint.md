# 2026-12-13: One local MCP endpoint shared by Claude Code and ChatGPT

**Status: built on branch `mcp-shared-http`, not released.** Owner request
(2026-12-13): local MCP integration has moved on since the 2.0 design; find the
current way for one app to serve both Claude Code and ChatGPT, and update the
implementation.

**What changed outside the app.** Researched 2026-12-13 against primary sources:

- **ChatGPT desktop app and Codex connect to local addresses.** The ChatGPT
  desktop app, the Codex CLI, and the Codex IDE extension share
  `~/.codex/config.toml` and accept a Streamable HTTP server by URL, with a
  bearer token or static headers
  (<https://developers.openai.com/codex/mcp>). In July 2026 the only route from
  ChatGPT was a public HTTPS tunnel; that is now true only of ChatGPT on the web.
  **Corrected the same day, after the owner tried it:** the local route is
  Codex only. In the ChatGPT desktop app it works in Codex tasks; an ordinary
  ChatGPT chat, desktop or web, does not read `~/.codex/config.toml` and still
  needs a tunnel (a public HTTPS one, or OpenAI's Secure MCP Tunnel, which was
  not known to this research and has not been tried). The tile was first
  labelled "ChatGPT" and is now "Codex". "ChatGPT" in the decisions below
  means Codex in that sense.
- **Claude Code connects to local addresses** with `claude mcp add --transport
  http` or a `"type": "http"` entry in `~/.claude.json`, with headers
  (<https://code.claude.com/docs/en/mcp>).
- **MCP 2026-07-28 made the protocol stateless.** No `initialize` handshake and
  no sessions; every request carries its version and client capabilities in
  `params._meta`; servers must implement `server/discover`; results carry
  `resultType`; list results carry `ttlMs` and `cacheScope`; Streamable HTTP
  requests carry `Mcp-Method` and `Mcp-Name` headers that the server must check
  against the body
  (<https://modelcontextprotocol.io/specification/2026-07-28/changelog>).
- **Apple has not shipped a system-wide MCP surface for third-party apps.** MCP
  support is documented for Xcode 27 only. App Intents remains the Siri and
  Apple Intelligence route and is a separate track.

**Decisions.**

1. **The embedded server is the shared connection.** Claude Code and ChatGPT
   (with Codex) are pointed at `http://127.0.0.1:PORT/mcp` with the access
   token as a header. This is the delivery the owner asked for from the start
   (embedded, a local address, no separate binary to manage), and it is now
   something both vendors support.
2. **Dual-era protocol on one endpoint.** A request carrying modern `_meta` is
   served statelessly under 2026-07-28; an `initialize` request gets the
   handshake under 2025-11-25 or earlier. The era is decided per request, so
   an older client and a newer one can use the server at the same time. This
   follows the specification's "dual-era server" model.
3. **Tool parity.** The embedded catalog grew from 7 tools to 15: the helper's
   13 plus `search` and `fetch`. Without this, moving Claude Code from the
   helper to the address would have taken eight tools away from it. A test on
   each side pins the shared 13 names.
4. **Claude Desktop stays on the stdio helper.** Its config file launches
   commands, and its custom connectors connect from Anthropic's servers, which
   cannot reach a loopback address. The helper also remains the way to query
   the library while Ephemeris is closed.
5. **The token goes in the client's config file in plain text.** Both clients
   offer environment-variable alternatives, but a GUI app's environment is not
   something a one-click setup can arrange. The threat model is unchanged from
   July: any local process can already read the library file, and the token
   exists to gate traffic that arrives through a tunnel.
6. **The Codex file is edited line by line, not parsed and rewritten.** Only
   the keys that say how the server is reached are replaced; the user's other
   settings under the table, and the rest of the file, are kept byte for byte.
   Layouts the editor cannot change safely (a dotted key or inline table that
   already defines the server) are refused with a message.

**Costs accepted.**

- Claude Code users who connected before this change used the helper, which
  works with Ephemeris closed. After reconnecting they need Ephemeris open.
  Existing helper entries keep working until the user connects again.
- Regenerating the token, or toggling the requirement, breaks connected
  clients until the user reconnects. The window says so.
- The server still runs requests on the main actor (ROADMAP item, unchanged).

**Not done, and why.**

- No OAuth. The specification's authorization framework is for servers with
  user accounts; a personal loopback server with a static token is what both
  clients' local configuration is built for.
- No `subscriptions/listen`, resources, or prompts. The catalog is static and
  the server declares only the `tools` capability.
- No `structuredContent`. Results stay as JSON text, which every client and
  every protocol revision reads.
- The stdio helper was not moved to the stateless revision. Claude Desktop
  still opens with `initialize`.

**Verified.** The unit tests pass, including new suites for the stateless
protocol, the tools, and the config writers. A debug build was launched and the
live endpoint exercised with curl: token gate, `server/discover`, stateless
`tools/list` and `tools/call`, header mismatch (400, `-32020`), the legacy
handshake, the new tools against the real library, and 405 on GET and DELETE.
After the owner connected the tile, `codex exec` called `get_corpus_summary`
through the written entry and got the library back. A one-off Claude Code
session pointed at the same address did the same, and the owner confirmed
Codex and Claude Desktop from their own sessions. Shipped in 2.1.

**Codex review.** One round, seven findings. Six accepted and fixed, each with
a test: the Codex file editor now keeps CRLF line endings and finds the
existing table in such a file; it skips table headers that sit inside
multi-line strings; it replaces dotted `http_headers.Authorization` keys rather
than leaving them to collide with the inline table it writes; it no longer
refuses a file because of a server whose name merely starts with `ephemeris`;
JSON-RPC batches are checked against the protocol version header and are
legacy only; a UUID filter that is not a string is an argument error instead of
being ignored (which had widened the query). One rejected as stated: quoted
table names (`[mcp_servers."ephemeris"]`) were already matched, and a test now
pins that. Within the sixth, JSON null is still read as "no filter". The live
curl check above was made before these fixes; the unit tests were rerun after
them. The fixes were not reviewed again.

# Connecting ChatGPT and Codex to Ephemeris

There are two ways for OpenAI's assistants to reach the Ephemeris MCP server,
and which one applies depends on which assistant you are talking to. The
distinction that matters is Codex versus ordinary ChatGPT, not desktop versus
web: an ordinary chat in the ChatGPT desktop app is in the second row.

| Assistant | How it connects | Tunnel needed |
|---|---|---|
| Codex: Codex tasks in the ChatGPT desktop app, Codex CLI, Codex IDE extension | Straight to the local address `http://127.0.0.1:PORT/mcp` | No |
| Ordinary ChatGPT chats (desktop app or chatgpt.com), deep research | A public HTTPS URL, or OpenAI's Secure MCP Tunnel | Yes |

## Codex (no tunnel)

Codex runs on your Mac in three places: Codex tasks in the ChatGPT desktop app,
the Codex CLI, and the Codex IDE extension. They share one MCP configuration,
`~/.codex/config.toml`, and can connect to a Streamable HTTP server at a local
address, so they talk to the embedded server directly. An ordinary ChatGPT
conversation does not read this file, even in the desktop app; asked about
Ephemeris, it will say it cannot see it.

**One click:** in Ephemeris, open **MCP Server** and choose **Connect to
Codex**. Grant access to the `.codex` folder when macOS asks. Ephemeris starts
its server if it is off and writes this table, leaving the rest of the file
as it is (a `.bak` copy of the previous file is kept beside it):

```toml
[mcp_servers.ephemeris]
url = "http://127.0.0.1:PORT/mcp"
http_headers = { Authorization = "Bearer <your token>" }
```

Restart ChatGPT (or start a new Codex session), and ask from a Codex task. To
check from Terminal, `codex mcp list` should show `ephemeris` as enabled. In the ChatGPT desktop app the
server appears under **Settings → MCP servers**; typing `/mcp` in the composer
lists connected servers.

**By hand:** in the ChatGPT desktop app, **Settings → MCP servers → Add server**,
choose **Streamable HTTP**, and enter the address from the Advanced section of
the MCP Server window. Add the access token as an `Authorization` header with
the value `Bearer <your token>`.

Things to know:

- Ephemeris has to be open while Codex uses the connection. The server comes
  back on its own each time Ephemeris opens.
- Reconnecting keeps any settings you added under the same table (for example
  per-tool approval modes); only the address and the token header are rewritten.
- If you regenerate the access token, or switch the token requirement off or
  on, choose **Connect to Codex** again so the file matches.
- The same server serves Claude Code at the same time; see the Help page
  "Connecting Claude or Codex (MCP)".

## Ordinary ChatGPT chats (tunnel)

Ordinary ChatGPT conversations, in the desktop app or on the web, connect from
OpenAI's servers. Those never connect to `localhost` and cannot see servers
behind a VPN or private network, so reaching Ephemeris from there takes a
tunnel. There are two kinds.

**OpenAI's Secure MCP Tunnel** keeps the server off the public internet: a
small program from OpenAI (`tunnel-client`) runs on your Mac, makes an
outbound connection to OpenAI, and forwards requests to the local address. It
needs an OpenAI Platform organization, a tunnel created there, and an API key,
and in ChatGPT the server is added under Plugins with the connection set to
Tunnel. OpenAI's guide is at
<https://github.com/openai/tunnel-client/blob/master/docs/end-user-guide.md>.
This route has not been tried with Ephemeris yet. Requests and answers still
pass through OpenAI on the way.

**A public HTTPS tunnel** publishes the local port at a public URL. The recipe
below uses this route.

### Recipe (cloudflared quick tunnel)

1. In Ephemeris, open the **MCP Server** window, start the server, and note
   the port in the status line. Under **Advanced**, copy the access token.
2. Install cloudflared: `brew install cloudflared`
3. Start a quick tunnel (replace `PORT`):

   ```sh
   cloudflared tunnel --url http://127.0.0.1:PORT
   ```

   cloudflared prints a `https://<random>.trycloudflare.com` URL. Quick
   tunnels are ephemeral: the URL changes each run. For a stable URL, create
   a named tunnel on a domain you control (`cloudflared tunnel create …`).
4. In ChatGPT, add a custom MCP server (OpenAI has moved and renamed
   this setting more than once; look for custom connectors or plugins with
   developer mode, which depends on your plan):
   - **URL**: `https://<your-tunnel-host>/mcp`
   - **Authentication**: custom header `Authorization: Bearer <your token>`
5. For deep research, the `search` and `fetch` tools are picked up
   automatically.

### Security notes for a tunnel

- The tunnel publishes your guiding library to the internet, gated only by
  the bearer token. Once it is up, remote traffic arrives at the loopback
  listener like any local client. Treat the token like a password; **Regenerate**
  it in the MCP Server window if it leaks, do not switch the token requirement
  off while a tunnel is running, and stop the tunnel when you're done.
- Requests carrying a browser `Origin` header are rejected regardless of
  token, so a hostile web page cannot ride a logged-in browser session.

## What the server provides

- **Streamable HTTP transport**, speaking both the stateless 2026-07-28
  revision (no handshake, `server/discover`, request headers checked against
  the body) and the handshake revisions back to 2024-11-05, on one endpoint.
- **Fifteen read-only tools**: the summary and per-record tools
  (`get_corpus_summary`, `list_rigs`, `get_rig`, `list_nights`, `get_night`,
  `list_sessions`, `list_observations`, `get_observation`, `list_annotations`,
  `list_ga_results`, `list_targets`, `get_aggregate_stats`, `get_help_topic`),
  plus `search` and `fetch`, the retrieval pair ChatGPT deep research requires.
- **Server instructions** that tell the assistant where to start and to keep
  PHD2-documented advice apart from heuristics when it summarizes.
- **Bearer-token auth**, required by default.
- **Read-only by construction** (`annotations.readOnlyHint` on every tool): a
  leaked token exposes reads, never writes.

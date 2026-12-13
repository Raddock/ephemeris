# Connecting ChatGPT to Ephemeris

There are two ways for ChatGPT to reach the Ephemeris MCP server, and which one
applies depends on where ChatGPT is running.

| Where ChatGPT runs | How it connects | Tunnel needed |
|---|---|---|
| ChatGPT desktop app, Codex CLI, Codex IDE extension | Straight to the local address `http://127.0.0.1:PORT/mcp` | No |
| ChatGPT on the web (chatgpt.com), deep research | A public HTTPS URL | Yes |

## ChatGPT desktop app and Codex (no tunnel)

The ChatGPT desktop app, the Codex CLI, and the Codex IDE extension run on your
Mac and share one MCP configuration, `~/.codex/config.toml`. They can connect to
a Streamable HTTP server at a local address, so they talk to the embedded
server directly.

**One click:** in Ephemeris, open **MCP Server** and choose **Connect to
ChatGPT**. Grant access to the `.codex` folder when macOS asks. Ephemeris starts
its server if it is off and writes this table, leaving the rest of the file
as it is (a `.bak` copy of the previous file is kept beside it):

```toml
[mcp_servers.ephemeris]
url = "http://127.0.0.1:PORT/mcp"
http_headers = { Authorization = "Bearer <your token>" }
```

Restart ChatGPT (or start a new Codex session). In the ChatGPT desktop app the
server appears under **Settings → MCP servers**; typing `/mcp` in the composer
lists connected servers.

**By hand:** in the ChatGPT desktop app, **Settings → MCP servers → Add server**,
choose **Streamable HTTP**, and enter the address from the Advanced section of
the MCP Server window. Add the access token as an `Authorization` header with
the value `Bearer <your token>`.

Things to know:

- Ephemeris has to be open while ChatGPT uses the connection. The server comes
  back on its own each time Ephemeris opens.
- Reconnecting keeps any settings you added under the same table (for example
  per-tool approval modes); only the address and the token header are rewritten.
- If you regenerate the access token, or switch the token requirement off or
  on, choose **Connect to ChatGPT** again so the file matches.
- The same server serves Claude Code at the same time; see the Help page
  "Connecting Claude or ChatGPT (MCP)".

## ChatGPT on the web (tunnel)

ChatGPT on the web connects from OpenAI's servers, which can only reach MCP
servers on **public HTTPS URLs**. They never connect to `localhost` and cannot
see servers behind a VPN or private network. Reaching Ephemeris from there
requires a tunnel that publishes the local port over HTTPS.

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
4. In ChatGPT on the web, add a custom MCP server (OpenAI has moved and renamed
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

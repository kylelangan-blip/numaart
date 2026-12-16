# Missed-call dispatch (callback queue)

A callback queue for one dealership (`src/config.js`). It sorts callers who hung up on Numa more than once by
how recoverable they still are (inside the 1-hour golden window → window passed → long overdue). It also shows
the store's peak second-call hours and produces a plain-text brief you can copy into a text or Slack, or print.

## Run

```bash
npm install
```

```bash
npm run dev          # Vite dev server, live-refresh API included
```

```bash
npm run preview      # production build, served by server/index.js on $PORT (default 3000)
```

The board starts from the seed snapshot in `src/seed.js`. Resolved callers and the last live pull are saved in
`localStorage`.

## Live refresh

**Refresh** sends `POST /api/missed-calls` to `server/missedCalls.js`, which calls the Claude Messages API with
the COPS MCP server attached (MCP connector, beta `mcp-client-2025-11-20`) and parses the JSON it returns. The
Anthropic credential stays on the server.

| Env var | Purpose |
|---|---|
| `ANTHROPIC_API_KEY` | Anthropic credential (or sign in with `ant auth login`) |
| `COPS_MCP_TOKEN` | Optional bearer token for the COPS MCP server |
| `COPS_MCP_URL` | Defaults to `https://numa-cops.tools.numa.dev/mcp` |
| `DISPATCH_MODEL` | Defaults to `claude-sonnet-4-6`, as in the original artifact |

## Changes from the original artifact

- `window.storage` is replaced with `localStorage`. The cache is read once at startup, not during render.
- The Anthropic call runs on the server instead of in the browser, and handles `pause_turn` while the COPS agent polls.
- `\u00b7`-style escapes that showed up as literal text inside JSX now render as `·` and `—`.
- Print mode now prints only the brief. The old CSS hid the brief's parent element, so it printed a blank page.
- Buttons use `onClick` instead of `onMouseDown`, so keyboards work. Countdowns re-render every 30 seconds.

# MCPPing

Native macOS menu bar MCP & REST alert server for AI agents.

## Features

- **Immediate Remote MCP + REST Server**: Launches directly into the macOS menu bar and binds an available TCP port across network interfaces (`0.0.0.0` / `::`) so both local and remote agents can connect immediately.
  - Supports **MCP Streamable HTTP** (`POST /mcp`, `GET /mcp`, `DELETE /mcp`) and **MCP HTTP+SSE** (`GET /sse`, `POST /messages`).
  - Exposes a **REST JSON endpoint** (`POST /api/alert`).
- **Menu Bar Dropdown & Active Alert Indicator**:
  - Custom menu bar icon lights up with an active badge indicator and count whenever notifications are stacked.
  - Click the menu bar icon to view and one-click copy the **MCP Endpoint**, one-click copy the **REST Endpoint**, or **Quit**.
- **Stacked Card-Deck Alerts**:
  - Slides out from the bottom-right screen edge (with margin), accompanied by a harmonic chime and fade-in transition.
  - Persistent until explicitly dismissed by the user.
  - Multiple alerts stack like a physical deck of cards with separated peeking edges:
    - Base card color remains identical across the stack while cards deeper in the stack progressively dim.
    - The top-most card features a continuous animated glowing border.
    - Navigate forward/backward through the deck via `‹` / `›` controls, trackpad swipe, or clicking any peeking card edge in the stack.
  - Displays the calling **Application / Agent**, the **Task**, and **Needed From You** (automatically omitted for informational-only alerts).

## MCP Tool (`send_alert`)

Connect any MCP client to the URL copied from the MCPPing menu bar dropdown (`http://<host>:<port>/mcp`):

```json
{
  "mcpServers": {
    "mcpping": {
      "url": "http://<host>:<port>/mcp"
    }
  }
}
```

Tool arguments for `send_alert`:
- `agent` *(string, required)*: Calling application or AI agent name.
- `task` *(string, required)*: Task summary.
- `needed_from_user` *(string, optional)*: What is needed from the user (omit when informational only).
- `informational_only` *(boolean, optional)*: Set `true` when no user action is required.

## REST Endpoint (`POST /api/alert`)

```bash
# Action-needed alert
curl -X POST http://<host>:<port>/api/alert \
  -H "Content-Type: application/json" \
  -d '{
    "agent": "Claude Code",
    "task": "Database Migration Ready",
    "needed_from_user": "Approve schema migration in terminal"
  }'

# Informational-only alert
curl -X POST http://<host>:<port>/api/alert \
  -H "Content-Type: application/json" \
  -d '{
    "agent": "Release Pipeline",
    "task": "Production deployment completed successfully",
    "informational_only": true
  }'
```

## Building Release App & DMG

```bash
./Scripts/package_release_dmg.sh
```

Produces `dist/MCPPing.app` and `MCPPing.dmg`.

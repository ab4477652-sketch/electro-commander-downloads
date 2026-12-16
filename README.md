# Electro Commander Downloads

Public distribution-only repository for the Electro Commander device agent.

- The private source repository remains separate: `electro-commander`.
- The MCP server and device registry remain hosted on Wispbyte.
- Releases contain only the device agent package; no server source or secrets are published.
- The installer verifies the release archive SHA-256 before installing it.
- First-time pairing is interactive and is validated by the Wispbyte ECS API.
- Each paired device receives its own device token, stored locally with restricted permissions.

## Install

```bash
curl -fsSL https://raw.githubusercontent.com/ab4477652-sketch/electro-commander-downloads/main/install.sh | sudo bash
```

Requires Debian/Ubuntu with systemd, Python 3.11+, curl, and an interactive terminal.

## Backend

The agent connects to `wss://ecs.wispbyte.app/ws/device`. The Wispbyte MCP server, pairing API, registry, and management endpoints are not hosted in this repository.

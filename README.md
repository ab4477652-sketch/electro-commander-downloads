# Electro Commander Downloads

Public distribution-only repository for the Electro Commander device agent.

- The private source repository remains separate: `electro-commander`.
- The MCP server and device registry are hosted separately from this repository.
- Releases contain only the device agent package; no server source or secrets are published.
- The installer verifies the release archive SHA-256 before installing it.
- First-time pairing is interactive and is validated by the ECS server.
- Each paired device receives its own device token, stored locally with restricted permissions.

## Install

```bash
curl -fsSL https://raw.githubusercontent.com/ab4477652-sketch/electro-commander-downloads/main/install.sh | sudo bash
```

Requires Debian/Ubuntu with systemd, Python 3.11+, curl, and an interactive terminal.

## Backend

The installer configures the agent to connect to
`wss://electro-commander.onrender.com/ws/device` by default.

To override the backend URL for a different ECS deployment, set `ECS_SERVER_URL`
in the environment before running the installer. Do not put pairing passwords
or bearer tokens in the installer or public repository.

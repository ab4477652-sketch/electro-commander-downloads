# Electro Commander Downloads

Public distribution-only repository for the Electro Commander device agent. The private source repository and server remain separate; no server secrets are published here.

## Linux (Debian/Ubuntu)

The existing command remains unchanged:

```bash
curl -fsSL https://raw.githubusercontent.com/ab4477652-sketch/electro-commander-downloads/main/install.sh | sudo bash
```

Current Linux installer requires systemd and Python 3.11+.

## Android (Termux)

```bash
curl -fsSL https://raw.githubusercontent.com/ab4477652-sketch/electro-commander-downloads/main/install-termux.sh | bash
```

No root or sudo is required. Keep Termux running while the agent is active.

## macOS

```bash
curl -fsSL https://raw.githubusercontent.com/ab4477652-sketch/electro-commander-downloads/main/install-macos.sh | bash
```

Installs a user LaunchAgent and a user-wide `ecs` command.

## Windows 10/11

Run in PowerShell:

```powershell
irm https://raw.githubusercontent.com/ab4477652-sketch/electro-commander-downloads/main/install.ps1 | iex
```

Adds `ecs` to the current user's PATH. Run `ecs` to connect.

All installers ask whether to register a new device or recover an existing one. Existing-device recovery requires both the old three-digit ID and the ECS pairing PIN.

## Status

Python 3.11+ is the current installer baseline. A Node.js agent implementation exists on the source feature branch. Java, Go, Rust and .NET agents, broader Linux distribution support, and architecture-specific CI are still in progress. Do not treat this feature branch as a production release until validation is complete.

# Electro Commander Downloads

Public distribution-only repository for the Electro Commander device agent. The private ECS server and its secrets are not included here.

## Linux (Debian/Ubuntu)

The original installation command remains unchanged:

```bash
curl -fsSL https://raw.githubusercontent.com/ab4477652-sketch/electro-commander-downloads/main/install.sh | sudo bash
```

Current Linux installer uses the Python agent and requires systemd plus Python 3.11+.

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

Adds `ecs` to the current user's PATH.

## Registration

Installers ask whether to register a new device or recover an existing one. Existing-device recovery requires both the old three-digit device ID and the ECS pairing PIN. The ID alone is not authentication.

## Runtime and architecture status

The ECS source feature branch now contains six protocol-client implementations: Python, Node.js, Java, Go, Rust and .NET. Cross-platform CI is being used to compile/check supported target combinations.

The public installers and v0.2.0 release asset still install the Python client. Runtime-selectable installation and downloadable architecture-specific packages are not yet released. Do not select another runtime or architecture until its CI build, installer, package checksum and device-level test have passed.

The original Linux curl command is reserved and will remain stable as the runtime selector is added.

#!/usr/bin/env bash
set -Eeuo pipefail
VERSION="0.2.0"
ARCHIVE="ecs-agent-${VERSION}.tar.gz"
SHA256="766bf33bc95ea8dce330392ae65563c852fd2ed16b2acf405f605e645639a179"
URL="https://github.com/ab4477652-sketch/electro-commander-downloads/releases/download/v${VERSION}/${ARCHIVE}"
INSTALL_DIR="$HOME/Library/Application Support/ElectroCommander"
STATE_DIR="$INSTALL_DIR/config"
SERVER="${ECS_SERVER_URL:-wss://electro-commander.onrender.com/ws/device}"
BIN_DIR="$HOME/.local/bin"
PLIST="$HOME/Library/LaunchAgents/com.electrocommander.agent.plist"
[[ "$(uname -s)" == "Darwin" ]] || { echo "macOS only." >&2; exit 1; }
PYTHON=""
for candidate in python3.13 python3.12 python3.11 python3; do
  if command -v "$candidate" >/dev/null 2>&1 && "$candidate" -c 'import sys; raise SystemExit(0 if sys.version_info >= (3,11) else 1)'; then PYTHON="$(command -v "$candidate")"; break; fi
done
if [[ -z "$PYTHON" ]]; then command -v brew >/dev/null || { echo "Install Homebrew and Python 3.11+ first."; exit 1; }; brew install python@3.12; PYTHON="$(brew --prefix python@3.12)/bin/python3.12"; fi
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
curl -fsSL "$URL" -o "$TMP/$ARCHIVE"
printf '%s  %s\n' "$SHA256" "$TMP/$ARCHIVE" | shasum -a 256 -c -
tar -xzf "$TMP/$ARCHIVE" -C "$TMP"
mkdir -p "$INSTALL_DIR" "$STATE_DIR" "$BIN_DIR" "$HOME/Library/LaunchAgents"
rm -rf "$INSTALL_DIR/agent"; cp -a "$TMP/agent" "$INSTALL_DIR/agent"
"$PYTHON" -m venv "$INSTALL_DIR/venv"
"$INSTALL_DIR/venv/bin/pip" install --disable-pip-version-check --upgrade pip
"$INSTALL_DIR/venv/bin/pip" install "$INSTALL_DIR/agent"
chmod 700 "$STATE_DIR"
cat > "$BIN_DIR/ecs" <<EOF
#!/usr/bin/env bash
export ECS_CONFIG_DIR="$STATE_DIR"
export ECS_SERVER_URL="$SERVER"
exec "$INSTALL_DIR/venv/bin/ecs" "\$@"
EOF
chmod 0755 "$BIN_DIR/ecs"
export ECS_CONFIG_DIR="$STATE_DIR" ECS_SERVER_URL="$SERVER"
ECS_INTERACTIVE_SETUP=1 ECS_PAIR_ONLY=1 "$INSTALL_DIR/venv/bin/ecs"
cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>Label</key><string>com.electrocommander.agent</string>
<key>ProgramArguments</key><array><string>$INSTALL_DIR/venv/bin/ecs</string></array>
<key>EnvironmentVariables</key><dict>
<key>ECS_CONFIG_DIR</key><string>$STATE_DIR</string>
<key>ECS_SERVER_URL</key><string>$SERVER</string>
</dict><key>RunAtLoad</key><true/><key>KeepAlive</key><true/>
</dict></plist>
EOF
grep -q 'HOME/.local/bin' "$HOME/.zprofile" 2>/dev/null || echo 'export PATH="$HOME/.local/bin:$PATH"' >> "$HOME/.zprofile"
launchctl bootout "gui/$(id -u)" "$PLIST" >/dev/null 2>&1 || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "Installed. Open a new terminal for the global 'ecs' command."

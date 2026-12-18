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
# Use a verified native runtime package when the v0.3.0 release manifest is available.
RUNTIME_VERSION="${ECS_AGENT_VERSION:-0.3.0}"
RUNTIME_BASE_URL="${ECS_RELEASE_BASE_URL:-https://github.com/ab4477652-sketch/electro-commander-downloads/releases/download/v${RUNTIME_VERSION}}"
RUNTIME_TMP="$(mktemp -d)"
trap 'rm -rf "$RUNTIME_TMP"' EXIT
if curl -fsSL "${RUNTIME_BASE_URL}/runtime-manifest.json" -o "${RUNTIME_TMP}/runtime-manifest.json" 2>/dev/null && \
   curl -fsSL "https://raw.githubusercontent.com/ab4477652-sketch/electro-commander-downloads/main/runtime-select.sh" -o "${RUNTIME_TMP}/runtime-select.sh" 2>/dev/null; then
  . "${RUNTIME_TMP}/runtime-select.sh"
  case "$(uname -m)" in x86_64|amd64) ECS_ARCH=x64 ;; arm64|aarch64) ECS_ARCH=arm64 ;; *) echo "Unsupported macOS architecture: $(uname -m)" >&2; exit 1 ;; esac
  ECS_SELECTION="$(ecs_select_package "${RUNTIME_TMP}/runtime-manifest.json" darwin "$ECS_ARCH" "${ECS_RUNTIME:-auto}")"
  IFS=$'\t' read -r ECS_SELECTED_RUNTIME ECS_TARGET ECS_ASSET ECS_SHA256 <<< "$ECS_SELECTION"
  ECS_RUNTIME_DIR="${INSTALL_DIR}/runtime-${ECS_SELECTED_RUNTIME}-${RUNTIME_VERSION}"
  curl --fail --silent --show-error --location "${RUNTIME_BASE_URL}/${ECS_ASSET}" -o "${RUNTIME_TMP}/${ECS_ASSET}"
  printf '%s  %s\n' "$ECS_SHA256" "${RUNTIME_TMP}/${ECS_ASSET}" | shasum -a 256 -c - >/dev/null || { echo "Runtime package checksum verification failed." >&2; exit 1; }
  rm -rf "$ECS_RUNTIME_DIR"; mkdir -p "$ECS_RUNTIME_DIR"
  tar -xzf "${RUNTIME_TMP}/${ECS_ASSET}" -C "$ECS_RUNTIME_DIR"
  case "$ECS_SELECTED_RUNTIME" in
    go|rust|dotnet)
      test -f "${ECS_RUNTIME_DIR}/ecs" || { echo "Runtime package is missing its ecs executable." >&2; exit 1; }
      chmod 0755 "${ECS_RUNTIME_DIR}/ecs"
      ECS_EXECUTABLE="${ECS_RUNTIME_DIR}/ecs"; ECS_EXEC_ARGS=""
      ;;
    node)
      if ! command -v node >/dev/null 2>&1 || ! node -e 'process.exit(Number(process.versions.node.split(".")[0]) >= 20 ? 0 : 1)'; then
        command -v brew >/dev/null 2>&1 || { echo "Install Homebrew to install Node.js 20+ or choose ECS_RUNTIME=go." >&2; exit 1; }
        brew install node
      fi
      node -e 'process.exit(Number(process.versions.node.split(".")[0]) >= 20 ? 0 : 1)' || { echo "Node.js 20+ is required." >&2; exit 1; }
      ECS_EXECUTABLE="$(command -v node)"; ECS_EXEC_ARGS="${ECS_RUNTIME_DIR}/src/cli.mjs"
      ;;
    python)
      ECS_PYTHON=""
      for candidate in python3.13 python3.12 python3.11 python3; do
        if command -v "$candidate" >/dev/null 2>&1 && "$candidate" -c 'import sys; raise SystemExit(0 if sys.version_info >= (3,11) else 1)'; then ECS_PYTHON="$(command -v "$candidate")"; break; fi
      done
      if [[ -z "$ECS_PYTHON" ]]; then
        command -v brew >/dev/null 2>&1 || { echo "Install Homebrew to install Python 3.12 or choose ECS_RUNTIME=go." >&2; exit 1; }
        brew install python@3.12; ECS_PYTHON="$(brew --prefix python@3.12)/bin/python3.12"
      fi
      ECS_VENV="${INSTALL_DIR}/venv-runtime-${RUNTIME_VERSION}"
      "$ECS_PYTHON" -m venv "$ECS_VENV"
      "$ECS_VENV/bin/pip" install --disable-pip-version-check --upgrade pip
      "$ECS_VENV/bin/pip" install "${ECS_RUNTIME_DIR}"/*.whl
      ECS_EXECUTABLE="${ECS_VENV}/bin/ecs"; ECS_EXEC_ARGS=""
      ;;
    java)
      if ! command -v java >/dev/null 2>&1 || ! java -version 2>&1 | grep -E 'version "(17|[2-9][0-9])' >/dev/null; then
        command -v brew >/dev/null 2>&1 || { echo "Install Homebrew to install Java 17+ or choose ECS_RUNTIME=go." >&2; exit 1; }
        brew install openjdk@17
        export PATH="$(brew --prefix openjdk@17)/bin:$PATH"
      fi
      java -version 2>&1 | grep -E 'version "(17|[2-9][0-9])' >/dev/null || { echo "Java 17+ is required." >&2; exit 1; }
      chmod 0755 "${ECS_RUNTIME_DIR}/java/bin/java"
      ECS_EXECUTABLE="${ECS_RUNTIME_DIR}/java/bin/java"; ECS_EXEC_ARGS=""
      ;;
  esac
  mkdir -p "$STATE_DIR" "$BIN_DIR" "$HOME/Library/LaunchAgents"; chmod 700 "$STATE_DIR"
  if [[ -n "$ECS_EXEC_ARGS" ]]; then
    printf '#!/usr/bin/env bash\nset -Eeuo pipefail\nexec "%s" "%s" "$@"\n' "$ECS_EXECUTABLE" "$ECS_EXEC_ARGS" > "${INSTALL_DIR}/ecs-runtime"
  else
    printf '#!/usr/bin/env bash\nset -Eeuo pipefail\nexec "%s" "$@"\n' "$ECS_EXECUTABLE" > "${INSTALL_DIR}/ecs-runtime"
  fi
  cat > "$BIN_DIR/ecs" <<EOF
#!/usr/bin/env bash
export ECS_CONFIG_DIR="${STATE_DIR}"
export ECS_SERVER_URL="${SERVER}"
exec "${INSTALL_DIR}/ecs-runtime" "\$@"
EOF
  chmod 0755 "$BIN_DIR/ecs"
  ECS_CONFIG_DIR="$STATE_DIR" ECS_SERVER_URL="$SERVER" ECS_INTERACTIVE_SETUP=1 ECS_PAIR_ONLY=1 "${INSTALL_DIR}/ecs-runtime"
  test -s "${STATE_DIR}/registration.json" || { echo "Pairing did not create a registration file." >&2; exit 1; }
  cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>Label</key><string>com.electrocommander.agent</string>
<key>ProgramArguments</key><array><string>${INSTALL_DIR}/ecs-runtime</string></array>
<key>EnvironmentVariables</key><dict>
<key>ECS_CONFIG_DIR</key><string>${STATE_DIR}</string>
<key>ECS_SERVER_URL</key><string>${SERVER}</string>
<key>PATH</key><string>${PATH}</string>
</dict><key>RunAtLoad</key><true/><key>KeepAlive</key><true/>
</dict></plist>
EOF
  grep -q 'HOME/.local/bin' "$HOME/.zprofile" 2>/dev/null || echo 'export PATH="$HOME/.local/bin:$PATH"' >> "$HOME/.zprofile"
  launchctl bootout "gui/$(id -u)" "$PLIST" >/dev/null 2>&1 || true
  launchctl bootstrap "gui/$(id -u)" "$PLIST"
  rm -rf "$RUNTIME_TMP"
  echo "Electro Commander installed using runtime: ${ECS_SELECTED_RUNTIME} (${ECS_TARGET})."
  echo "Global command: ecs | LaunchAgent: ${PLIST}"
  exit 0
fi
rm -rf "$RUNTIME_TMP"
echo "Runtime release manifest not available; using the compatible Python 0.2.0 installer."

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

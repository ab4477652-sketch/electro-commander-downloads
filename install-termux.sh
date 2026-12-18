#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
VERSION="0.2.0"
ARCHIVE="ecs-agent-${VERSION}.tar.gz"
SHA256="766bf33bc95ea8dce330392ae65563c852fd2ed16b2acf405f605e645639a179"
URL="https://github.com/ab4477652-sketch/electro-commander-downloads/releases/download/v${VERSION}/${ARCHIVE}"
INSTALL_DIR="${PREFIX}/opt/electro-commander"
STATE_DIR="${HOME}/.config/electro-commander"
SERVER="${ECS_SERVER_URL:-wss://electro-commander.onrender.com/ws/device}"
[[ -n "${PREFIX:-}" && "${PREFIX}" == *com.termux* ]] || { echo "Termux only." >&2; exit 1; }
pkg update -y
pkg install -y python curl tar coreutils
python -c 'import sys; raise SystemExit(0 if sys.version_info >= (3,11) else 1)' || { echo "Python 3.11+ required."; exit 1; }
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
curl -fsSL "$URL" -o "$TMP/$ARCHIVE"
printf '%s  %s\n' "$SHA256" "$TMP/$ARCHIVE" | sha256sum -c -
tar -xzf "$TMP/$ARCHIVE" -C "$TMP"
mkdir -p "$INSTALL_DIR" "$STATE_DIR" "$PREFIX/bin"; chmod 700 "$STATE_DIR"
rm -rf "$INSTALL_DIR/agent"; cp -a "$TMP/agent" "$INSTALL_DIR/agent"
python -m venv "$INSTALL_DIR/venv"
"$INSTALL_DIR/venv/bin/pip" install --disable-pip-version-check --upgrade pip
"$INSTALL_DIR/venv/bin/pip" install "$INSTALL_DIR/agent"
cat > "$PREFIX/bin/ecs" <<EOF
#!/data/data/com.termux/files/usr/bin/bash
export ECS_CONFIG_DIR="$STATE_DIR"
export ECS_SERVER_URL="$SERVER"
exec "$INSTALL_DIR/venv/bin/ecs" "\$@"
EOF
chmod 0755 "$PREFIX/bin/ecs"
ECS_CONFIG_DIR="$STATE_DIR" ECS_SERVER_URL="$SERVER" ECS_INTERACTIVE_SETUP=1 ECS_PAIR_ONLY=1 "$INSTALL_DIR/venv/bin/ecs"
echo "Installed. Run 'ecs' in Termux to connect; keep Termux running."

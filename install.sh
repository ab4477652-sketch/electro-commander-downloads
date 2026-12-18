#!/usr/bin/env bash
set -Eeuo pipefail

OWNER="ab4477652-sketch"
REPO="electro-commander-downloads"
VERSION="0.2.0"
ARCHIVE="ecs-agent-${VERSION}.tar.gz"
BASE_URL="https://github.com/${OWNER}/${REPO}/releases/download/v${VERSION}"
EXPECTED_SHA256="766bf33bc95ea8dce330392ae65563c852fd2ed16b2acf405f605e645639a179"
INSTALL_DIR="/opt/electro-commander"
STATE_DIR="/var/lib/ecs-agent/config"
SERVICE_FILE="/etc/systemd/system/ecs-agent.service"
GLOBAL_COMMAND="/usr/local/bin/ecs"
ECS_SERVER_URL="${ECS_SERVER_URL:-wss://electro-commander.onrender.com/ws/device}"

if [[ "${EUID}" -ne 0 ]]; then
  echo "Run this installer with sudo or as root." >&2
  exit 1
fi
if [[ ! -r /dev/tty ]]; then
  echo "An interactive terminal is required for first-time device pairing." >&2
  exit 1
fi
command -v curl >/dev/null || { echo "curl is required."; exit 1; }
command -v sha256sum >/dev/null || { echo "sha256sum is required."; exit 1; }
command -v systemctl >/dev/null || { echo "systemd is required."; exit 1; }

. /etc/os-release
PYTHON_BIN=""
for candidate in python3.13 python3.12 python3.11 python3; do
  if command -v "$candidate" >/dev/null 2>&1 && "$candidate" -c 'import sys; raise SystemExit(0 if sys.version_info >= (3,11) else 1)'; then
    PYTHON_BIN="$(command -v "$candidate")"
    break
  fi
done

if [[ -z "$PYTHON_BIN" ]] && command -v apt-get >/dev/null; then
  apt-get update
  DEBIAN_FRONTEND=noninteractive apt-get install -y curl ca-certificates python3-pip
  if ! apt-cache show python3.11 >/dev/null 2>&1 && [[ "$ID" == "ubuntu" ]]; then
    DEBIAN_FRONTEND=noninteractive apt-get install -y software-properties-common
    add-apt-repository -y ppa:deadsnakes/ppa
    apt-get update
  fi
  DEBIAN_FRONTEND=noninteractive apt-get install -y python3.11 python3.11-venv
  PYTHON_BIN="$(command -v python3.11)"
fi

if [[ -z "$PYTHON_BIN" ]] || ! "$PYTHON_BIN" -c 'import sys; raise SystemExit(0 if sys.version_info >= (3,11) else 1)'; then
  echo "Python 3.11 or newer is required; install Python 3.11+ and its venv package." >&2
  exit 1
fi
echo "Using Python: $PYTHON_BIN ($("$PYTHON_BIN" --version))"

if ! id ecs >/dev/null 2>&1; then
  useradd --system --home-dir /var/lib/ecs-agent --create-home --shell /usr/sbin/nologin ecs
fi
install -d -o root -g root -m 0755 "$INSTALL_DIR"
install -d -o ecs -g ecs -m 0700 "$STATE_DIR"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
curl --fail --silent --show-error --location "${BASE_URL}/${ARCHIVE}" -o "${TMP}/${ARCHIVE}"
printf '%s  %s\n' "$EXPECTED_SHA256" "${TMP}/${ARCHIVE}" | sha256sum --check --status || {
  echo "Agent archive checksum verification failed." >&2
  exit 1
}
tar -xzf "${TMP}/${ARCHIVE}" -C "${TMP}"
test -f "${TMP}/agent/pyproject.toml" || { echo "Invalid agent archive."; exit 1; }
rm -rf "${INSTALL_DIR}/agent"
cp -a "${TMP}/agent" "${INSTALL_DIR}/agent"
"$PYTHON_BIN" -m venv "$INSTALL_DIR/venv"
"${INSTALL_DIR}/venv/bin/pip" install --disable-pip-version-check --upgrade pip
"${INSTALL_DIR}/venv/bin/pip" install "${INSTALL_DIR}/agent"

echo
echo "Configure this Electro Commander device."
echo "Choose new registration or existing-device recovery."
echo "Existing-device recovery requires the old device ID and ECS pairing PIN."
echo "Backend: ${ECS_SERVER_URL}"
runuser -u ecs -- env ECS_CONFIG_DIR="${STATE_DIR}" ECS_SERVER_URL="${ECS_SERVER_URL}" ECS_INTERACTIVE_SETUP=1 ECS_PAIR_ONLY=1 "${INSTALL_DIR}/venv/bin/ecs" </dev/tty
test -s "${STATE_DIR}/registration.json" || { echo "Pairing did not create a registration file."; exit 1; }
chown -R ecs:ecs /var/lib/ecs-agent
chmod 0700 "${STATE_DIR}"
chmod 0600 "${STATE_DIR}/registration.json"
if [[ -f "${STATE_DIR}/registration.backup.json" ]]; then
  chmod 0600 "${STATE_DIR}/registration.backup.json"
fi

cat > "${SERVICE_FILE}" <<EOF
[Unit]
Description=Electro Commander Agent
Wants=network-online.target
After=network-online.target

[Service]
Type=simple
User=ecs
Group=ecs
Environment=ECS_CONFIG_DIR=${STATE_DIR}
Environment=ECS_SERVER_URL=${ECS_SERVER_URL}
ExecStart=${INSTALL_DIR}/venv/bin/ecs
Restart=always
RestartSec=5
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=strict
ProtectHome=true
ReadWritePaths=${STATE_DIR}

[Install]
WantedBy=multi-user.target
EOF

cat > "${GLOBAL_COMMAND}" <<EOF
#!/usr/bin/env bash
set -Eeuo pipefail
if [[ "\${EUID}" -eq 0 ]]; then
  exec runuser -u ecs -- env ECS_CONFIG_DIR="${STATE_DIR}" ECS_SERVER_URL="${ECS_SERVER_URL}" "${INSTALL_DIR}/venv/bin/ecs" "\$@"
fi
exec sudo -u ecs env ECS_CONFIG_DIR="${STATE_DIR}" ECS_SERVER_URL="${ECS_SERVER_URL}" "${INSTALL_DIR}/venv/bin/ecs" "\$@"
EOF
chmod 0755 "${GLOBAL_COMMAND}"

systemctl daemon-reload
systemctl enable --now ecs-agent.service

echo
echo "Electro Commander agent installed and started."
echo "Backend: ${ECS_SERVER_URL}"
echo "Global command: ecs (stop ecs-agent first before launching a second foreground agent)"
echo "Check status: systemctl status ecs-agent"
echo "View logs:    journalctl -u ecs-agent -f"

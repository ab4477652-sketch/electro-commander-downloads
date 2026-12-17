#!/usr/bin/env bash
set -Eeuo pipefail

OWNER="ab4477652-sketch"
REPO="electro-commander-downloads"
VERSION="0.1.0"
ARCHIVE="ecs-agent-${VERSION}.tar.gz"
BASE_URL="https://github.com/${OWNER}/${REPO}/releases/download/v${VERSION}"
EXPECTED_SHA256="c5ac62aa515db2053edc192370eb381a1ad0bff3d393080efd80f5619a7acdc9"
INSTALL_DIR="/opt/electro-commander"
STATE_DIR="/var/lib/ecs-agent/config"
SERVICE_FILE="/etc/systemd/system/ecs-agent.service"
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
if command -v apt-get >/dev/null; then
  apt-get update
  DEBIAN_FRONTEND=noninteractive apt-get install -y python3 python3-venv python3-pip curl ca-certificates
fi

python3 -c 'import sys; raise SystemExit(0 if sys.version_info >= (3,11) else 1)' || {
  echo "Python 3.11 or newer is required." >&2
  exit 1
}

if ! id ecs >/dev/null 2>&1; then
  useradd --system --home-dir /var/lib/ecs-agent --create-home --shell /usr/sbin/nologin ecs
fi
install -d -o root -g root -m 0755 "${INSTALL_DIR}"
install -d -o ecs -g ecs -m 0700 "${STATE_DIR}"

TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT
curl --fail --silent --show-error --location "${BASE_URL}/${ARCHIVE}" -o "${TMP}/${ARCHIVE}"
printf '%s  %s\n' "${EXPECTED_SHA256}" "${TMP}/${ARCHIVE}" | sha256sum --check --status || {
  echo "Agent archive checksum verification failed." >&2
  exit 1
}
tar -xzf "${TMP}/${ARCHIVE}" -C "${TMP}"
test -f "${TMP}/agent/pyproject.toml" || { echo "Invalid agent archive."; exit 1; }
rm -rf "${INSTALL_DIR}/agent"
cp -a "${TMP}/agent" "${INSTALL_DIR}/agent"
python3 -m venv "${INSTALL_DIR}/venv"
"${INSTALL_DIR}/venv/bin/pip" install --disable-pip-version-check --upgrade pip
"${INSTALL_DIR}/venv/bin/pip" install "${INSTALL_DIR}/agent"

echo
echo "Pair this device with Electro Commander."
echo "The pairing password is checked by the ECS server."
echo "Backend: ${ECS_SERVER_URL}"
runuser -u ecs -- env ECS_CONFIG_DIR="${STATE_DIR}" ECS_SERVER_URL="${ECS_SERVER_URL}" "${INSTALL_DIR}/venv/bin/ecs" </dev/tty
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

systemctl daemon-reload
systemctl enable --now ecs-agent.service
echo
echo "Electro Commander agent installed and started."
echo "Backend: ${ECS_SERVER_URL}"
echo "Check status: systemctl status ecs-agent"
echo "View logs:    journalctl -u ecs-agent -f"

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

. /etc/os-release
PYTHON_BIN=""
for candidate in python3.13 python3.12 python3.11 python3; do
  if command -v "$candidate" >/dev/null 2>&1 && "$candidate" -c 'import sys; raise SystemExit(0 if sys.version_info >= (3,11) else 1)'; then
    PYTHON_BIN="$(command -v "$candidate")"
    break
  fi
done

# Prefer a verified cross-platform runtime package when the v0.3.0 release manifest exists.
. /etc/os-release
RUNTIME_VERSION="${ECS_AGENT_VERSION:-0.3.0}"
RUNTIME_BASE_URL="${ECS_RELEASE_BASE_URL:-https://github.com/${OWNER}/${REPO}/releases/download/v${RUNTIME_VERSION}}"
RUNTIME_TMP="$(mktemp -d)"
trap 'rm -rf "$RUNTIME_TMP"' EXIT
if curl -fsSL "${RUNTIME_BASE_URL}/runtime-manifest.json" -o "${RUNTIME_TMP}/runtime-manifest.json" 2>/dev/null && \
   curl -fsSL "https://raw.githubusercontent.com/${OWNER}/${REPO}/main/runtime-select.sh" -o "${RUNTIME_TMP}/runtime-select.sh" 2>/dev/null; then
  # shellcheck source=/dev/null
  . "${RUNTIME_TMP}/runtime-select.sh"
  case "$(uname -m)" in x86_64|amd64) ECS_ARCH=x64 ;; aarch64|arm64) ECS_ARCH=arm64 ;; armv7l|armv7*) ECS_ARCH=arm ;; *) echo "Unsupported Linux architecture: $(uname -m)" >&2; exit 1 ;; esac
  ECS_SELECTION="$(ecs_select_package "${RUNTIME_TMP}/runtime-manifest.json" linux "$ECS_ARCH" "${ECS_RUNTIME:-auto}")"
  IFS=$'\t' read -r ECS_SELECTED_RUNTIME ECS_TARGET ECS_ASSET ECS_SHA256 <<< "$ECS_SELECTION"
  if ! id ecs >/dev/null 2>&1; then useradd --system --home-dir /var/lib/ecs-agent --create-home --shell /usr/sbin/nologin ecs; fi
  ECS_RUNTIME_DIR="${INSTALL_DIR}/runtime-${ECS_SELECTED_RUNTIME}-${RUNTIME_VERSION}"
  curl --fail --silent --show-error --location "${RUNTIME_BASE_URL}/${ECS_ASSET}" -o "${RUNTIME_TMP}/${ECS_ASSET}"
  printf '%s  %s\n' "$ECS_SHA256" "${RUNTIME_TMP}/${ECS_ASSET}" | sha256sum --check --status || { echo "Runtime package checksum verification failed." >&2; exit 1; }
  rm -rf "$ECS_RUNTIME_DIR"; install -d -o root -g root -m 0755 "$ECS_RUNTIME_DIR"
  tar -xzf "${RUNTIME_TMP}/${ECS_ASSET}" -C "$ECS_RUNTIME_DIR"
  case "$ECS_SELECTED_RUNTIME" in
    go|rust|dotnet)
      test -f "${ECS_RUNTIME_DIR}/ecs" || { echo "Runtime package is missing its ecs executable." >&2; exit 1; }
      chmod 0755 "${ECS_RUNTIME_DIR}/ecs"
      ECS_EXECUTABLE="${ECS_RUNTIME_DIR}/ecs"; ECS_EXEC_ARGS=""
      ;;
    node)
      if ! command -v node >/dev/null 2>&1 || ! node -e 'process.exit(Number(process.versions.node.split(".")[0]) >= 20 ? 0 : 1)'; then
        if command -v apt-get >/dev/null 2>&1; then apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y nodejs
        elif command -v dnf >/dev/null 2>&1; then dnf install -y nodejs
        elif command -v yum >/dev/null 2>&1; then yum install -y nodejs
        fi
      fi
      command -v node >/dev/null 2>&1 && node -e 'process.exit(Number(process.versions.node.split(".")[0]) >= 20 ? 0 : 1)' || { echo "Node.js 20+ is required for ECS_RUNTIME=node; choose auto (Go) or install Node.js 20+." >&2; exit 1; }
      ECS_EXECUTABLE="$(command -v node)"; ECS_EXEC_ARGS="${ECS_RUNTIME_DIR}/src/cli.mjs"
      ;;
    python)
      ECS_PYTHON=""
      for candidate in python3.13 python3.12 python3.11 python3; do
        if command -v "$candidate" >/dev/null 2>&1 && "$candidate" -c 'import sys; raise SystemExit(0 if sys.version_info >= (3,11) else 1)'; then ECS_PYTHON="$(command -v "$candidate")"; break; fi
      done
      if [[ -z "$ECS_PYTHON" ]]; then
        if command -v apt-get >/dev/null 2>&1; then
          apt-get update
          if [[ "${ID:-}" == ubuntu ]] && ! apt-cache show python3.11 >/dev/null 2>&1; then
            DEBIAN_FRONTEND=noninteractive apt-get install -y software-properties-common
            add-apt-repository -y ppa:deadsnakes/ppa
            apt-get update
          fi
          DEBIAN_FRONTEND=noninteractive apt-get install -y python3.11 python3.11-venv
          ECS_PYTHON="$(command -v python3.11 || true)"
        elif command -v dnf >/dev/null 2>&1; then
          dnf install -y python3.11; ECS_PYTHON="$(command -v python3.11 || true)"
        elif command -v yum >/dev/null 2>&1; then
          yum install -y python3.11; ECS_PYTHON="$(command -v python3.11 || true)"
        fi
      fi
      [[ -n "$ECS_PYTHON" ]] || { echo "Python 3.11+ is required for ECS_RUNTIME=python." >&2; exit 1; }
      ECS_VENV="${INSTALL_DIR}/venv-runtime-${RUNTIME_VERSION}"
      "$ECS_PYTHON" -m venv "$ECS_VENV"
      "$ECS_VENV/bin/pip" install --disable-pip-version-check --upgrade pip
      "$ECS_VENV/bin/pip" install "${ECS_RUNTIME_DIR}"/*.whl
      ECS_EXECUTABLE="${ECS_VENV}/bin/ecs"; ECS_EXEC_ARGS=""
      ;;
    java)
      if ! command -v java >/dev/null 2>&1 || ! java -version 2>&1 | grep -E 'version "(17|[2-9][0-9])'; then
        if command -v apt-get >/dev/null 2>&1; then apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y openjdk-17-jre-headless
        elif command -v dnf >/dev/null 2>&1; then dnf install -y java-17-openjdk-headless
        elif command -v yum >/dev/null 2>&1; then yum install -y java-17-openjdk-headless
        fi
      fi
      command -v java >/dev/null 2>&1 && java -version 2>&1 | grep -E 'version "(17|[2-9][0-9])' || { echo "Java 17+ is required for ECS_RUNTIME=java." >&2; exit 1; }
      chmod 0755 "${ECS_RUNTIME_DIR}/java/bin/java"
      ECS_EXECUTABLE="${ECS_RUNTIME_DIR}/java/bin/java"; ECS_EXEC_ARGS=""
      ;;
  esac
  if [[ -n "$ECS_EXEC_ARGS" ]]; then
    printf '#!/usr/bin/env bash\nset -Eeuo pipefail\nexec "%s" "%s" "$@"\n' "$ECS_EXECUTABLE" "$ECS_EXEC_ARGS" > "${INSTALL_DIR}/ecs-runtime"
  else
    printf '#!/usr/bin/env bash\nset -Eeuo pipefail\nexec "%s" "$@"\n' "$ECS_EXECUTABLE" > "${INSTALL_DIR}/ecs-runtime"
  fi
  chmod 0755 "${INSTALL_DIR}/ecs-runtime"
  install -d -o ecs -g ecs -m 0700 "$STATE_DIR"
  runuser -u ecs -- env ECS_CONFIG_DIR="$STATE_DIR" ECS_SERVER_URL="$ECS_SERVER_URL" ECS_INTERACTIVE_SETUP=1 ECS_PAIR_ONLY=1 "${INSTALL_DIR}/ecs-runtime" </dev/tty
  test -s "${STATE_DIR}/registration.json" || { echo "Pairing did not create a registration file." >&2; exit 1; }
  chown -R ecs:ecs /var/lib/ecs-agent
  chmod 0700 "$STATE_DIR"; chmod 0600 "${STATE_DIR}/registration.json"
  if command -v systemctl >/dev/null 2>&1; then
    cat > "$SERVICE_FILE" <<EOF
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
ExecStart=${INSTALL_DIR}/ecs-runtime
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
  fi
  cat > "$GLOBAL_COMMAND" <<EOF
#!/usr/bin/env bash
set -Eeuo pipefail
if [[ "\${EUID}" -eq 0 ]]; then exec runuser -u ecs -- env ECS_CONFIG_DIR="${STATE_DIR}" ECS_SERVER_URL="${ECS_SERVER_URL}" "${INSTALL_DIR}/ecs-runtime" "\$@"; fi
exec sudo -u ecs env ECS_CONFIG_DIR="${STATE_DIR}" ECS_SERVER_URL="${ECS_SERVER_URL}" "${INSTALL_DIR}/ecs-runtime" "\$@"
EOF
  chmod 0755 "$GLOBAL_COMMAND"
  if command -v systemctl >/dev/null 2>&1; then systemctl daemon-reload; systemctl enable --now ecs-agent.service; else echo "systemd not detected; run 'ecs' manually to connect."; fi
  rm -rf "$RUNTIME_TMP"
  echo "Electro Commander installed using runtime: ${ECS_SELECTED_RUNTIME} (${ECS_TARGET})."
  if command -v systemctl >/dev/null 2>&1; then echo "Global command: ecs | Service: systemctl status ecs-agent"; else echo "Global command: ecs | Start manually with: ecs"; fi
  exit 0
fi
rm -rf "$RUNTIME_TMP"
echo "Runtime release manifest not available; using the compatible Python 0.2.0 installer."
command -v systemctl >/dev/null || { echo "The legacy Python installer requires systemd; use a v0.3.0 runtime package or install systemd." >&2; exit 1; }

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

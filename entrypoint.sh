#!/usr/bin/env bash
set -euo pipefail

RUNNER_DIR="/home/runner/actions-runner"
RUNNER_VERSION="2.334.0"
RUNNER_SHA256="048024cd2c848eb6f14d5646d56c13a4def2ae7ee3ad12122bee960c56f3d271"
export RUNNER_DIR RUNNER_VERSION RUNNER_SHA256

cleanup_runner_session() {
  if [ ! -d "$RUNNER_DIR" ]; then
    return
  fi

  pkill -f "Runner.Listener" >/dev/null 2>&1 || true
  pkill -f "Runner.Worker" >/dev/null 2>&1 || true

  cd "$RUNNER_DIR"
  rm -f .runner .credentials .credentials_rsaparams .env .path .service
  rm -rf _diag _work/.runner_file_commands
}

bootstrap_runner() {
  if [ ! -d "$RUNNER_DIR" ]; then
    mkdir -p "$RUNNER_DIR"
  fi
  if [ ! -w "$RUNNER_DIR" ]; then
    sudo chown -R "$(id -u)":"$(id -g)" "$RUNNER_DIR" 2>/dev/null || true
  fi

  if [ -z "${ACTIONS_RUNNER_URL:-}" ] || [ -z "${ACTIONS_RUNNER_TOKEN:-}" ]; then
    echo "Runner not configured. Set ACTIONS_RUNNER_URL and ACTIONS_RUNNER_TOKEN to auto-configure." >&2
    return
  fi

  cd "$RUNNER_DIR"

  if [ -f ".runner" ] && [ -x "./config.sh" ]; then
    ./config.sh remove --unattended --token "${ACTIONS_RUNNER_TOKEN}" >/dev/null 2>&1 || true
  fi
  cleanup_runner_session

  if [ ! -f "actions-runner-linux-x64-${RUNNER_VERSION}.tar.gz" ]; then
    curl -fsSL -o "actions-runner-linux-x64-${RUNNER_VERSION}.tar.gz" \
      "https://github.com/actions/runner/releases/download/v${RUNNER_VERSION}/actions-runner-linux-x64-${RUNNER_VERSION}.tar.gz"
  fi

  echo "${RUNNER_SHA256}  actions-runner-linux-x64-${RUNNER_VERSION}.tar.gz" | shasum -a 256 -c
  tar xzf "actions-runner-linux-x64-${RUNNER_VERSION}.tar.gz"

  local name_arg=""
  local labels_arg=""
  if [ -n "${ACTIONS_RUNNER_NAME:-}" ]; then
    name_arg="--name ${ACTIONS_RUNNER_NAME}"
    labels_arg="--labels ${ACTIONS_RUNNER_NAME}"
  fi

  ./config.sh --unattended --replace --url "${ACTIONS_RUNNER_URL}" --token "${ACTIONS_RUNNER_TOKEN}" ${name_arg} ${labels_arg}
}

if ! pgrep -x dockerd >/dev/null 2>&1; then
  if [ "$(id -u)" -eq 0 ]; then
    dockerd --host=unix:///var/run/docker.sock &
  else
    sudo -E dockerd --host=unix:///var/run/docker.sock &
  fi
fi

# Wait until Docker daemon is ready.
for _ in $(seq 1 30); do
  if docker info >/dev/null 2>&1; then
    break
  fi
  sleep 1
done

if [ "$(id -u)" -eq 0 ] && [ -n "${RUN_AS_USER:-}" ]; then
  sudo -E -u "${RUN_AS_USER}" -- bash -lc "$(declare -f cleanup_runner_session); $(declare -f bootstrap_runner); bootstrap_runner"
  exec sudo -E -u "${RUN_AS_USER}" -- "$@"
fi

bootstrap_runner
if [ "$(id -u)" -ne 0 ]; then
  exec "$@"
fi

exec "$@"

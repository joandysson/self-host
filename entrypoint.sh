#!/usr/bin/env bash
set -euo pipefail

RUNNER_DIR="/home/runner/actions-runner"
RUNNER_VERSION="${ACTIONS_RUNNER_VERSION:-2.330.0}"
RUNNER_SHA256="${ACTIONS_RUNNER_SHA256:-af5c33fa94f3cc33b8e97937939136a6b04197e6dadfcfb3b6e33ae1bf41e79a}"
export RUNNER_DIR RUNNER_VERSION RUNNER_SHA256

bootstrap_runner() {
  if [ ! -d "$RUNNER_DIR" ]; then
    mkdir -p "$RUNNER_DIR"
  fi
  if [ ! -w "$RUNNER_DIR" ]; then
    sudo chown -R "$(id -u)":"$(id -g)" "$RUNNER_DIR" 2>/dev/null || true
  fi

  if [ -f "$RUNNER_DIR/.runner" ]; then
    return
  fi

  if [ -z "${ACTIONS_RUNNER_URL:-}" ] || [ -z "${ACTIONS_RUNNER_TOKEN:-}" ]; then
    echo "Runner not configured. Set ACTIONS_RUNNER_URL and ACTIONS_RUNNER_TOKEN to auto-configure." >&2
    return
  fi

  cd "$RUNNER_DIR"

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
  fi
  if [ -n "${ACTIONS_RUNNER_LABELS:-}" ]; then
    labels_arg="--labels ${ACTIONS_RUNNER_LABELS}"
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
  sudo -E -u "${RUN_AS_USER}" -- bash -lc "$(declare -f bootstrap_runner); bootstrap_runner" 2>/dev/null || true
  exec sudo -E -u "${RUN_AS_USER}" -- "$@"
fi

bootstrap_runner 2>/dev/null || true
if [ "$(id -u)" -ne 0 ]; then
  exec "$@"
fi

exec "$@"

#!/usr/bin/env bash
set -euo pipefail

RUNNER_DIR="/home/runner/actions-runner"
RUNNER_VERSION="2.334.0"
RUNNER_SHA256="048024cd2c848eb6f14d5646d56c13a4def2ae7ee3ad12122bee960c56f3d271"
TOKEN_STATE_FILE=".actions_runner_token_sha256"
export RUNNER_DIR RUNNER_VERSION RUNNER_SHA256 TOKEN_STATE_FILE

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

runner_token_hash() {
  printf "%s" "${ACTIONS_RUNNER_URL}|${ACTIONS_RUNNER_NAME:-}|${ACTIONS_RUNNER_TOKEN:-}|${GITHUB_PAT_TOKEN:-${GH_TOKEN:-${GITHUB_TOKEN:-}}}" | sha256sum | awk '{print $1}'
}

runner_is_configured() {
  [ -f ".runner" ] && [ -f ".credentials" ] && [ -x "./run.sh" ]
}

ensure_runner_package() {
  if [ ! -f "actions-runner-linux-x64-${RUNNER_VERSION}.tar.gz" ]; then
    curl -fsSL -o "actions-runner-linux-x64-${RUNNER_VERSION}.tar.gz" \
      "https://github.com/actions/runner/releases/download/v${RUNNER_VERSION}/actions-runner-linux-x64-${RUNNER_VERSION}.tar.gz"
  fi

  echo "${RUNNER_SHA256}  actions-runner-linux-x64-${RUNNER_VERSION}.tar.gz" | shasum -a 256 -c

  if [ ! -x "./config.sh" ] || [ ! -x "./run.sh" ]; then
    tar xzf "actions-runner-linux-x64-${RUNNER_VERSION}.tar.gz"
  fi
}

resolve_registration_token() {
  local api_token="${GITHUB_PAT_TOKEN:-${GH_TOKEN:-${GITHUB_TOKEN:-}}}"
  local runner_url="${ACTIONS_RUNNER_URL#https://github.com/}"
  local api_url=""
  local token=""

  if [ -z "${api_token}" ]; then
    printf "%s" "${ACTIONS_RUNNER_TOKEN}"
    return
  fi

  runner_url="${runner_url%/}"
  if [[ "${runner_url}" == */* ]]; then
    api_url="https://api.github.com/repos/${runner_url}/actions/runners/registration-token"
  else
    api_url="https://api.github.com/orgs/${runner_url}/actions/runners/registration-token"
  fi

  token="$(curl -sS -X POST \
    -H "Authorization: Bearer ${api_token}" \
    -H "Accept: application/vnd.github+json" \
    -H "X-GitHub-Api-Version: 2022-11-28" \
    "${api_url}" | jq -r '.token // empty')" || token=""

  if [ -z "${token}" ]; then
    if [ -n "${ACTIONS_RUNNER_TOKEN:-}" ]; then
      echo "Could not create a registration token through the GitHub API. Falling back to ACTIONS_RUNNER_TOKEN." >&2
      printf "%s" "${ACTIONS_RUNNER_TOKEN}"
      return
    fi

    echo "Could not create a GitHub Actions runner registration token for ${ACTIONS_RUNNER_URL}." >&2
    exit 1
  fi

  printf "%s" "${token}"
}

bootstrap_runner() {
  if [ ! -d "$RUNNER_DIR" ]; then
    mkdir -p "$RUNNER_DIR"
  fi
  if [ ! -w "$RUNNER_DIR" ]; then
    sudo chown -R "$(id -u)":"$(id -g)" "$RUNNER_DIR" 2>/dev/null || true
  fi

  if [ -z "${ACTIONS_RUNNER_URL:-}" ]; then
    echo "Runner not configured. Set ACTIONS_RUNNER_URL to auto-configure." >&2
    return
  fi

  if [ -z "${ACTIONS_RUNNER_TOKEN:-}" ] && [ -z "${GITHUB_PAT_TOKEN:-${GH_TOKEN:-${GITHUB_TOKEN:-}}}" ]; then
    echo "Runner not configured. Set ACTIONS_RUNNER_TOKEN or GITHUB_PAT_TOKEN to auto-configure." >&2
    return
  fi

  cd "$RUNNER_DIR"

  local current_token_hash=""
  local previous_token_hash=""
  current_token_hash="$(runner_token_hash)"
  if [ -f "${TOKEN_STATE_FILE}" ]; then
    previous_token_hash="$(cat "${TOKEN_STATE_FILE}")"
  fi

  if runner_is_configured; then
    if [ -z "${previous_token_hash}" ]; then
      printf "%s\n" "${current_token_hash}" > "${TOKEN_STATE_FILE}"
      echo "Runner already configured. Saved current token state and skipped reconfiguration." >&2
      return
    fi

    if [ "${previous_token_hash}" = "${current_token_hash}" ]; then
      echo "Runner already configured with this token. Skipping reconfiguration." >&2
      return
    fi
  fi

  ensure_runner_package

  local registration_token=""
  registration_token="$(resolve_registration_token)"

  if [ -f ".runner" ] && [ -x "./config.sh" ]; then
    ./config.sh remove --unattended --token "${registration_token}" >/dev/null 2>&1 || true
  fi
  cleanup_runner_session
  tar xzf "actions-runner-linux-x64-${RUNNER_VERSION}.tar.gz"

  local name_arg=""
  local labels_arg=""
  if [ -n "${ACTIONS_RUNNER_NAME:-}" ]; then
    name_arg="--name ${ACTIONS_RUNNER_NAME}"
    labels_arg="--labels ${ACTIONS_RUNNER_NAME}"
  fi

  ./config.sh --unattended --replace --url "${ACTIONS_RUNNER_URL}" --token "${registration_token}" ${name_arg} ${labels_arg}
  printf "%s\n" "${current_token_hash}" > "${TOKEN_STATE_FILE}"
}

start_docker_daemon() {
  if docker info >/dev/null 2>&1; then
    return
  fi

  if pgrep -x dockerd >/dev/null 2>&1; then
    return
  fi

  if [ -f /var/run/docker.pid ] && ! kill -0 "$(cat /var/run/docker.pid)" >/dev/null 2>&1; then
    if [ "$(id -u)" -eq 0 ]; then
      rm -f /var/run/docker.pid
    else
      sudo rm -f /var/run/docker.pid
    fi
  fi

  if [ "$(id -u)" -eq 0 ]; then
    dockerd --host=unix:///var/run/docker.sock &
  else
    sudo -E dockerd --host=unix:///var/run/docker.sock &
  fi
}

start_docker_daemon

if [ "$(id -u)" -eq 0 ]; then
  :
else
  if ! sudo -n true >/dev/null 2>&1; then
    echo "Passwordless sudo is required to manage Docker inside the runner container." >&2
    exit 1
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
  sudo -E -u "${RUN_AS_USER}" -- bash -lc "$(declare -f cleanup_runner_session); $(declare -f runner_token_hash); $(declare -f runner_is_configured); $(declare -f ensure_runner_package); $(declare -f resolve_registration_token); $(declare -f bootstrap_runner); bootstrap_runner"
  exec sudo -E -u "${RUN_AS_USER}" -- "$@"
fi

bootstrap_runner
if [ "$(id -u)" -ne 0 ]; then
  exec "$@"
fi

exec "$@"

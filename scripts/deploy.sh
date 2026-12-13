#!/usr/bin/env bash
printf 'host_len=%s user_len=%s\n' "${#DEPLOY_HOST}" "${#DEPLOY_USER}"
[[ "$DEPLOY_HOST" =~ ^[0-9A-Za-z.-]+$ ]] && echo "host format OK" || echo "host format BAD"

set -Eeuo pipefail

# -------------------------------------------------
# Required variables
# -------------------------------------------------
: "${DEPLOY_HOST=$(printf '%s' "$DEPLOY_HOST" | tr -d '[:space:]')}"
: "${DEPLOY_USER=$(printf '%s' "$DEPLOY_USER" | tr -d '[:space:]')}"
: "${DEPLOY_SSH_KEY=$(printf '%s' "$DEPLOY_SSH_KEY" | tr -d '[:space:]')}"
: "${DEPLOY_KNOWN_HOSTS=$(printf '%s' "$DEPLOY_KNOWN_HOSTS" | tr -d '[:space:]')}"
: "${IMAGE_REF:?IMAGE_REF is required}"
: "${APP_PORT:?APP_PORT is required}"
: "${STACK_NAME:?STACK_NAME is required}"
: "${DEPLOY_PATH:?DEPLOY_PATH is required}"
: "${REGISTRY_USER:?REGISTRY_USER is required}"
: "${REGISTRY_TOKEN:?REGISTRY_TOKEN is required}"

# Light cleaning (only remove leading/trailing whitespace)
DEPLOY_HOST=$(printf '%s' "$DEPLOY_HOST" | xargs)
DEPLOY_USER=$(printf '%s' "$DEPLOY_USER" | xargs)

# -------------------------------------------------
# Prepare SSH files
# -------------------------------------------------
KEY_FILE="${RUNNER_TEMP}/approval_deploy"
KNOWN_HOSTS_FILE="${RUNNER_TEMP}/known_hosts"

printf '%s\n' "$DEPLOY_SSH_KEY" > "$KEY_FILE"
printf '%s\n' "$DEPLOY_KNOWN_HOSTS" > "$KNOWN_HOSTS_FILE"
chmod 600 "$KEY_FILE"
chmod 644 "$KNOWN_HOSTS_FILE"

SSH_TARGET="${DEPLOY_USER}@${DEPLOY_HOST}"
: "${SSH_PORT:=22}"
SSH_OPTIONS=(
  -i "$KEY_FILE"
  -o BatchMode=yes
  -o IdentitiesOnly=yes
  -o StrictHostKeyChecking=yes
  -o UserKnownHostsFile="$KNOWN_HOSTS_FILE"
  -p "$SSH_PORT"
)

# -------------------------------------------------
# Deploy
# -------------------------------------------------
ssh "${SSH_OPTIONS[@]}" "$SSH_TARGET" "mkdir -p '$DEPLOY_PATH'"

scp "${SSH_OPTIONS[@]}" compose.deploy.yaml "${SSH_TARGET}:${DEPLOY_PATH}/compose.deploy.yaml"

printf '%s' "$REGISTRY_TOKEN" | ssh "${SSH_OPTIONS[@]}" "$SSH_TARGET" "
  set -eu
  cd '$DEPLOY_PATH'
  printf '%s\n' 'IMAGE_REF=$IMAGE_REF' 'APP_PORT=$APP_PORT' > .env

  DOCKER_CONFIG_DIR=\$(mktemp -d)
  trap 'rm -rf \"\$DOCKER_CONFIG_DIR\"' EXIT
  export DOCKER_CONFIG=\"\$DOCKER_CONFIG_DIR\"

  docker login ghcr.io --username '$REGISTRY_USER' --password-stdin
  docker compose -p '$STACK_NAME' -f compose.deploy.yaml pull
  docker compose -p '$STACK_NAME' -f compose.deploy.yaml up --detach --remove-orphans

  test -n \"\$(docker compose -p '$STACK_NAME' -f compose.deploy.yaml ps --status running --quiet)\"
  docker compose -p '$STACK_NAME' -f compose.deploy.yaml ps
"
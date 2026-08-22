#!/usr/bin/env bash
set -euo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
env_file="$script_dir/.env"
state_dir="$script_dir/state"
compose=(docker compose --project-directory "$script_dir" -f "$script_dir/compose.yaml")

ensure_local_state() {
  mkdir -p "$state_dir/runner"
  chmod 700 "$state_dir"

  if [[ ! -f "$env_file" ]]; then
    umask 077
    local password
    password=$(openssl rand -hex 18)
    printf '%s\n' \
      'GITEA_ADMIN_USER=gitea-admin' \
      "GITEA_ADMIN_PASSWORD=$password" \
      'GITEA_API_TOKEN=' \
      'GITEA_RUNNER_REGISTRATION_TOKEN=' >"$env_file"
  fi

  # shellcheck disable=SC1090
  source "$env_file"
}

set_env_value() {
  local key=$1 value=$2 temporary
  temporary="$env_file.tmp"
  awk -v key="$key" -v value="$value" '
    BEGIN { found = 0 }
    index($0, key "=") == 1 { print key "=" value; found = 1; next }
    { print }
    END { if (!found) print key "=" value }
  ' "$env_file" >"$temporary"
  chmod 600 "$temporary"
  mv "$temporary" "$env_file"
}

wait_for_gitea() {
  local attempt
  for attempt in $(seq 1 90); do
    if curl --noproxy '*' --fail --silent http://127.0.0.1:3100/api/healthz >/dev/null; then
      return 0
    fi
    sleep 2
  done
  echo 'Gitea did not become healthy within three minutes.' >&2
  return 1
}

bootstrap_admin() {
  if ! "${compose[@]}" exec -T --user git gitea \
    gitea admin user list 2>/dev/null | awk '{print $2}' | \
    grep --fixed-strings --line-regexp --quiet "$GITEA_ADMIN_USER"; then
    "${compose[@]}" exec -T --user git gitea \
      gitea admin user create \
      --username "$GITEA_ADMIN_USER" \
      --password "$GITEA_ADMIN_PASSWORD" \
      --email gitea-admin@localhost.invalid \
      --admin \
      --must-change-password=false
  fi
}

bootstrap_api_token() {
  if [[ -z ${GITEA_API_TOKEN:-} ]]; then
    local token token_name
    token_name="local-integration-$(openssl rand -hex 4)"
    token=$("${compose[@]}" exec -T --user git gitea \
      gitea admin user generate-access-token \
      --username "$GITEA_ADMIN_USER" \
      --token-name "$token_name" \
      --scopes all \
      --raw | tr -d '\r\n')
    set_env_value GITEA_API_TOKEN "$token"
    GITEA_API_TOKEN=$token
  fi
}

bootstrap_runner_token() {
  if [[ -z ${GITEA_RUNNER_REGISTRATION_TOKEN:-} ]]; then
    local token
    token=$("${compose[@]}" exec -T --user git gitea \
      gitea actions generate-runner-token | tr -d '\r\n')
    set_env_value GITEA_RUNNER_REGISTRATION_TOKEN "$token"
    GITEA_RUNNER_REGISTRATION_TOKEN=$token
  fi
}

bootstrap_ssh_key() {
  local private_key="$state_dir/id_ed25519"
  local public_key="$private_key.pub"
  if [[ ! -f "$private_key" ]]; then
    ssh-keygen -q -t ed25519 -f "$private_key" -C local-gitea-integration -N ''
  fi

  if ! curl --noproxy '*' --fail --silent --show-error \
    --header "Authorization: token $GITEA_API_TOKEN" \
    http://gitea.localhost:3100/api/v1/user/keys | \
    jq --exit-status --arg title local-integration \
      'any(.[]; .title == $title)' >/dev/null; then
    local key_payload
    key_payload=$(jq --null-input --compact-output \
      --arg title local-integration \
      --arg key "$(<"$public_key")" \
      '{title: $title, key: $key, read_only: false}')
    curl --noproxy '*' --fail --silent --show-error \
      --header "Authorization: token $GITEA_API_TOKEN" \
      --header 'Content-Type: application/json' \
      --data "$key_payload" \
      http://gitea.localhost:3100/api/v1/user/keys >/dev/null
  fi
}

wait_for_runner() {
  local attempt
  for attempt in $(seq 1 30); do
    if "${compose[@]}" ps --status running --services | \
      grep --fixed-strings --line-regexp --quiet runner; then
      sleep 2
      if "${compose[@]}" logs --no-color --tail 30 runner | \
        grep --fixed-strings --quiet 'declare successfully'; then
        return 0
      fi
    fi
    sleep 2
  done
  echo 'Gitea Runner did not become ready.' >&2
  "${compose[@]}" logs --no-color --tail 80 runner >&2
  return 1
}

up() {
  ensure_local_state
  "${compose[@]}" up --detach gitea
  wait_for_gitea
  bootstrap_admin
  bootstrap_api_token
  bootstrap_ssh_key
  bootstrap_runner_token
  export GITEA_RUNNER_REGISTRATION_TOKEN
  "${compose[@]}" up --detach runner
  wait_for_runner
  echo 'Gitea is ready at http://gitea.localhost:3100/'
  echo "Run '$0 credentials' to display the local test login."
}

status() {
  ensure_local_state
  export GITEA_RUNNER_REGISTRATION_TOKEN
  "${compose[@]}" ps
  if curl --noproxy '*' --fail --silent http://127.0.0.1:3100/api/healthz >/dev/null; then
    echo 'HTTP API: healthy'
  else
    echo 'HTTP API: unavailable'
  fi
}

credentials() {
  ensure_local_state
  printf 'URL:      %s\nUsername: %s\nPassword: %s\nAPI token: %s\n' \
    'http://gitea.localhost:3100/' \
    "$GITEA_ADMIN_USER" \
    "$GITEA_ADMIN_PASSWORD" \
    "${GITEA_API_TOKEN:-not generated; run up first}"
}

smoke() {
  ensure_local_state
  if [[ -z ${GITEA_API_TOKEN:-} ]]; then
    echo "No API token found. Run '$0 up' first." >&2
    return 1
  fi

  local api=http://gitea.localhost:3100/api/v1
  local repo=actions-smoke
  local repo_url="ssh://git@gitea.localhost:2223/$GITEA_ADMIN_USER/$repo.git"
  local code temporary ssh_command previous_run_id body run_id run_status run_conclusion attempt
  code=$(curl --noproxy '*' --silent --output /dev/null --write-out '%{http_code}' \
    --header "Authorization: token $GITEA_API_TOKEN" \
    "$api/repos/$GITEA_ADMIN_USER/$repo")
  if [[ $code == 404 ]]; then
    curl --noproxy '*' --fail --silent --show-error \
      --header "Authorization: token $GITEA_API_TOKEN" \
      --header 'Content-Type: application/json' \
      --data '{"name":"actions-smoke","private":true,"default_branch":"main"}' \
      "$api/user/repos" >/dev/null
  elif [[ $code != 200 ]]; then
    echo "Unexpected repository API response: HTTP $code" >&2
    return 1
  fi

  if [[ ! -f "$state_dir/id_ed25519" ]]; then
    echo "No local Gitea SSH key found. Run '$0 up' first." >&2
    return 1
  fi
  previous_run_id=$(curl --noproxy '*' --fail --silent --show-error \
    --header "Authorization: token $GITEA_API_TOKEN" \
    "$api/repos/$GITEA_ADMIN_USER/$repo/actions/runs?limit=1" | \
    jq -r '.workflow_runs[0].id // 0')
  temporary=$(mktemp -d)
  trap 'rm -rf -- "$temporary"' RETURN
  ssh_command="ssh -i $state_dir/id_ed25519 -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=$state_dir/known_hosts"
  GIT_SSH_COMMAND="$ssh_command" git clone --quiet "$repo_url" "$temporary/repo"
  mkdir -p "$temporary/repo/.gitea/workflows"
  printf '# Gitea Actions smoke test\n' >"$temporary/repo/README.md"
  date --iso-8601=seconds >"$temporary/repo/run-id.txt"
  printf '%s\n' \
    'name: Smoke test' \
    'on: [push]' \
    'jobs:' \
    '  test:' \
    '    runs-on: docker' \
    '    steps:' \
    '      - run: echo "Gitea Actions runner is working"' \
    >"$temporary/repo/.gitea/workflows/smoke.yml"
  git -C "$temporary/repo" config user.name 'Gitea Smoke Test'
  git -C "$temporary/repo" config user.email gitea-smoke@localhost.invalid
  git -C "$temporary/repo" add .
  git -C "$temporary/repo" commit --quiet --message 'Run Gitea Actions smoke test'
  GIT_SSH_COMMAND="$ssh_command" git -C "$temporary/repo" push --quiet origin HEAD:main
  echo "Smoke workflow pushed: http://gitea.localhost:3100/$GITEA_ADMIN_USER/$repo/actions"

  for attempt in $(seq 1 60); do
    body=$(curl --noproxy '*' --fail --silent --show-error \
      --header "Authorization: token $GITEA_API_TOKEN" \
      "$api/repos/$GITEA_ADMIN_USER/$repo/actions/runs?limit=1")
    run_id=$(jq -r '.workflow_runs[0].id // 0' <<<"$body")
    run_status=$(jq -r '.workflow_runs[0].status // "pending"' <<<"$body")
    run_conclusion=$(jq -r '.workflow_runs[0].conclusion // ""' <<<"$body")
    if [[ $run_id != "$previous_run_id" ]]; then
      case ${run_conclusion:-$run_status} in
        success)
          echo "Smoke workflow passed (run $run_id)."
          return 0
          ;;
        failure|cancelled|canceled|skipped|blocked)
          echo "Smoke workflow finished with status '${run_conclusion:-$run_status}' (run $run_id)." >&2
          return 1
          ;;
      esac
    fi
    sleep 2
  done
  echo 'Smoke workflow did not finish within two minutes.' >&2
  return 1
}

case ${1:-up} in
  up) up ;;
  down) ensure_local_state; export GITEA_RUNNER_REGISTRATION_TOKEN; "${compose[@]}" down ;;
  status) status ;;
  logs) ensure_local_state; export GITEA_RUNNER_REGISTRATION_TOKEN; "${compose[@]}" logs --follow --tail 100 ;;
  credentials) credentials ;;
  smoke) smoke ;;
  reset)
    if [[ ${2:-} != --yes ]]; then
      echo "This removes the local Gitea database and credentials. Re-run with: $0 reset --yes" >&2
      exit 2
    fi
    ensure_local_state
    export GITEA_RUNNER_REGISTRATION_TOKEN
    "${compose[@]}" down --volumes --remove-orphans
    rm -rf -- "$state_dir"
    rm -f -- "$env_file"
    ;;
  *)
    echo "Usage: $0 {up|down|status|logs|credentials|smoke|reset --yes}" >&2
    exit 2
    ;;
esac

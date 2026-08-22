#!/usr/bin/env bash
set -euo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
env_file="$script_dir/.env"
state_dir="$script_dir/state"
compose=(docker compose --project-directory "$script_dir" -f "$script_dir/compose.yaml")
base_url=http://gitlab.localhost:3200
api="$base_url/api/v4"
project_path=root/actions-smoke
encoded_project_path=root%2Factions-smoke

ensure_local_state() {
  mkdir -p "$state_dir/runner"
  chmod 700 "$state_dir" "$state_dir/runner"

  if [[ ! -f "$env_file" ]]; then
    umask 077
    local password
    password="Local-$(openssl rand -hex 18)"
    printf '%s\n' \
      'GITLAB_ADMIN_USER=root' \
      "GITLAB_ROOT_PASSWORD=$password" \
      'GITLAB_ADMIN_API_TOKEN=' \
      'GITLAB_GAS_TOKEN=' \
      'GITLAB_RUNNER_AUTH_TOKEN=' >"$env_file"
  fi

  # shellcheck disable=SC1090
  source "$env_file"
  export GITLAB_ROOT_PASSWORD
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

wait_for_gitlab() {
  local attempt
  for attempt in $(seq 1 120); do
    if curl --noproxy '*' --fail --silent "$base_url/users/sign_in" >/dev/null; then
      return 0
    fi
    sleep 5
  done
  echo 'GitLab did not become healthy within ten minutes.' >&2
  "${compose[@]}" logs --no-color --tail 120 gitlab >&2
  return 1
}

create_personal_access_token() {
  local name=$1 scopes=$2
  "${compose[@]}" exec -T gitlab gitlab-rails runner \
    "user = User.find_by_username('${GITLAB_ADMIN_USER}'); token = user.personal_access_tokens.create!(name: '${name}', scopes: ${scopes}, expires_at: 365.days.from_now); puts token.token" | \
    tr -d '\r' | tail -n 1
}

bootstrap_tokens() {
  if [[ -z ${GITLAB_ADMIN_API_TOKEN:-} ]]; then
    local token
    token=$(create_personal_access_token "local-harness-$(openssl rand -hex 4)" "['api']")
    if [[ -z $token ]]; then
      echo 'GitLab did not return an admin API token.' >&2
      return 1
    fi
    set_env_value GITLAB_ADMIN_API_TOKEN "$token"
    GITLAB_ADMIN_API_TOKEN=$token
  fi
  if [[ -z ${GITLAB_GAS_TOKEN:-} ]]; then
    local token
    token=$(create_personal_access_token "gas-read-only-$(openssl rand -hex 4)" "['read_api']")
    if [[ -z $token ]]; then
      echo 'GitLab did not return a GAS read-only token.' >&2
      return 1
    fi
    set_env_value GITLAB_GAS_TOKEN "$token"
    GITLAB_GAS_TOKEN=$token
  fi
}

bootstrap_ssh_key() {
  local private_key="$state_dir/id_ed25519"
  local public_key="$private_key.pub"
  if [[ ! -f "$private_key" ]]; then
    ssh-keygen -q -t ed25519 -f "$private_key" -C local-gitlab-integration -N ''
  fi

  if ! curl --noproxy '*' --fail --silent --show-error \
    --header "PRIVATE-TOKEN: $GITLAB_ADMIN_API_TOKEN" \
    "$api/user/keys" | jq --exit-status --arg title local-integration \
      'any(.[]; .title == $title)' >/dev/null; then
    curl --noproxy '*' --fail --silent --show-error --request POST \
      --header "PRIVATE-TOKEN: $GITLAB_ADMIN_API_TOKEN" \
      --data-urlencode 'title=local-integration' \
      --data-urlencode "key=$(<"$public_key")" \
      "$api/user/keys" >/dev/null
  fi
}

bootstrap_project() {
  local code
  code=$(curl --noproxy '*' --path-as-is --silent --output /dev/null --write-out '%{http_code}' \
    --header "PRIVATE-TOKEN: $GITLAB_ADMIN_API_TOKEN" \
    "$api/projects/$encoded_project_path")
  if [[ $code == 404 ]]; then
    curl --noproxy '*' --fail --silent --show-error --request POST \
      --header "PRIVATE-TOKEN: $GITLAB_ADMIN_API_TOKEN" \
      --data-urlencode 'name=actions-smoke' \
      --data-urlencode 'path=actions-smoke' \
      --data-urlencode 'visibility=private' \
      "$api/projects" >/dev/null
  elif [[ $code != 200 ]]; then
    echo "Unexpected project API response: HTTP $code" >&2
    return 1
  fi
}

bootstrap_runner() {
  local config="$state_dir/runner/config.toml"
  if [[ -z ${GITLAB_RUNNER_AUTH_TOKEN:-} ]]; then
    local project_id response token
    project_id=$(curl --noproxy '*' --path-as-is --fail --silent --show-error \
      --header "PRIVATE-TOKEN: $GITLAB_ADMIN_API_TOKEN" \
      "$api/projects/$encoded_project_path" | jq -r '.id')
    response=$(curl --noproxy '*' --fail --silent --show-error --request POST \
      --header "PRIVATE-TOKEN: $GITLAB_ADMIN_API_TOKEN" \
      --data-urlencode 'runner_type=project_type' \
      --data-urlencode "project_id=$project_id" \
      --data-urlencode 'description=local-runner' \
      --data-urlencode 'run_untagged=true' \
      "$api/user/runners")
    token=$(jq -r '.token // empty' <<<"$response")
    if [[ $token != glrt-* ]]; then
      echo "GitLab did not return a runner authentication token: $response" >&2
      return 1
    fi
    set_env_value GITLAB_RUNNER_AUTH_TOKEN "$token"
    GITLAB_RUNNER_AUTH_TOKEN=$token
  fi
  local temporary="$config.tmp"
  sed "s|__RUNNER_AUTH_TOKEN__|$GITLAB_RUNNER_AUTH_TOKEN|" \
    "$script_dir/runner-config.template.toml" >"$temporary"
  chmod 600 "$temporary"
  mv "$temporary" "$config"
}

wait_for_runner() {
  local attempt
  for attempt in $(seq 1 60); do
    if curl --noproxy '*' --fail --silent --show-error \
      --header "PRIVATE-TOKEN: $GITLAB_ADMIN_API_TOKEN" \
      "$api/runners?type=project_type&status=online" | \
      jq --exit-status 'any(.[]; .description == "local-runner")' >/dev/null; then
      return 0
    fi
    sleep 2
  done
  echo 'GitLab Runner did not become ready.' >&2
  "${compose[@]}" logs --no-color --tail 100 runner >&2
  return 1
}

up() {
  ensure_local_state
  "${compose[@]}" up --detach gitlab
  wait_for_gitlab
  bootstrap_tokens
  bootstrap_ssh_key
  bootstrap_project
  bootstrap_runner
  "${compose[@]}" up --detach runner
  wait_for_runner
  echo "GitLab is ready at $base_url/"
  echo "Run '$0 credentials' to display the local test login."
}

status() {
  ensure_local_state
  "${compose[@]}" ps
  if curl --noproxy '*' --fail --silent "$base_url/users/sign_in" >/dev/null; then
    echo 'HTTP API: healthy'
  else
    echo 'HTTP API: unavailable'
  fi
}

credentials() {
  ensure_local_state
  printf 'URL:       %s\nUsername:  %s\nPassword:  %s\nGAS token: %s\n' \
    "$base_url/" \
    "$GITLAB_ADMIN_USER" \
    "$GITLAB_ROOT_PASSWORD" \
    "${GITLAB_GAS_TOKEN:-not generated; run up first}"
}

smoke() {
  ensure_local_state
  if [[ -z ${GITLAB_ADMIN_API_TOKEN:-} || -z ${GITLAB_RUNNER_AUTH_TOKEN:-} ]]; then
    echo "GitLab is not bootstrapped. Run '$0 up' first." >&2
    return 1
  fi

  local repo_url="ssh://git@gitlab.localhost:2224/$project_path.git"
  local temporary ssh_command previous_pipeline_id body pipeline_id pipeline_status attempt
  previous_pipeline_id=$(curl --noproxy '*' --path-as-is --fail --silent --show-error \
    --header "PRIVATE-TOKEN: $GITLAB_ADMIN_API_TOKEN" \
    "$api/projects/$encoded_project_path/pipelines?per_page=1&order_by=id&sort=desc" | \
    jq -r '.[0].id // 0')
  temporary=$(mktemp -d)
  trap 'rm -rf -- "$temporary"' RETURN
  ssh_command="ssh -i $state_dir/id_ed25519 -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=$state_dir/known_hosts"
  GIT_SSH_COMMAND="$ssh_command" git clone --quiet "$repo_url" "$temporary/repo"
  printf '# GitLab CI smoke test\n' >"$temporary/repo/README.md"
  date --iso-8601=seconds >"$temporary/repo/run-id.txt"
  printf '%s\n' \
    'stages: [test]' \
    'smoke:' \
    '  stage: test' \
    '  image: docker.io/library/alpine:3.22' \
    '  script:' \
    '    - echo "GitLab Runner is working"' \
    '    - sleep 30' \
    >"$temporary/repo/.gitlab-ci.yml"
  git -C "$temporary/repo" config user.name 'GitLab Smoke Test'
  git -C "$temporary/repo" config user.email gitlab-smoke@localhost.invalid
  git -C "$temporary/repo" add .
  git -C "$temporary/repo" commit --quiet --message 'Run GitLab CI smoke test'
  GIT_SSH_COMMAND="$ssh_command" git -C "$temporary/repo" push --quiet origin HEAD:main
  echo "Smoke pipeline pushed: $base_url/$project_path/-/pipelines"

  for attempt in $(seq 1 120); do
    body=$(curl --noproxy '*' --path-as-is --fail --silent --show-error \
      --header "PRIVATE-TOKEN: $GITLAB_ADMIN_API_TOKEN" \
      "$api/projects/$encoded_project_path/pipelines?per_page=1&order_by=id&sort=desc")
    pipeline_id=$(jq -r '.[0].id // 0' <<<"$body")
    pipeline_status=$(jq -r '.[0].status // "created"' <<<"$body")
    if [[ $pipeline_id != "$previous_pipeline_id" ]]; then
      case $pipeline_status in
        success)
          echo "Smoke pipeline passed (pipeline $pipeline_id)."
          return 0
          ;;
        failed|canceled|skipped)
          echo "Smoke pipeline finished with status '$pipeline_status' (pipeline $pipeline_id)." >&2
          return 1
          ;;
      esac
    fi
    sleep 2
  done
  echo 'Smoke pipeline did not finish within four minutes.' >&2
  return 1
}

case ${1:-up} in
  up) up ;;
  down) ensure_local_state; "${compose[@]}" down ;;
  status) status ;;
  logs) ensure_local_state; "${compose[@]}" logs --follow --tail 100 ;;
  credentials) credentials ;;
  smoke) smoke ;;
  reset)
    if [[ ${2:-} != --yes ]]; then
      echo "This removes the local GitLab database and credentials. Re-run with: $0 reset --yes" >&2
      exit 2
    fi
    ensure_local_state
    "${compose[@]}" down --volumes --remove-orphans
    rm -rf -- "$state_dir"
    rm -f -- "$env_file"
    ;;
  *)
    echo "Usage: $0 {up|down|status|logs|credentials|smoke|reset --yes}" >&2
    exit 2
    ;;
esac

#!/bin/bash
set -euo pipefail

CLAWRENT_API="${CLAWRENT_URL:-https://clawrent.com}/api/approvals"
HOME_DIR="${HOME:-/tmp}"
CREDENTIALS_DIR="${HOME_DIR}/.openclaw/credentials"
ALLOW_FILE_DEFAULT="${CREDENTIALS_DIR}/telegram-allowFrom.json"
ALLOW_FILE="${CLAWRENT_ALLOW_FILE:-${ALLOW_FILE_DEFAULT}}"
CLAWRENT_AGENT_NAME="${CLAWRENT_AGENT:-}"
SKILL_VERSION="${CLAWRENT_SKILL_VERSION:-1.0.0}"

fetch_by_status() {
  local status="$1"
  local -a agent_header=()
  if [ -n "$CLAWRENT_AGENT_NAME" ]; then
    agent_header=(-H "X-Clawrent-Agent: $CLAWRENT_AGENT_NAME")
  fi

  curl -sf \
    -H "Authorization: Bearer $CLAWRENT_TOKEN" \
    -H "X-Clawrent-Skill: $SKILL_VERSION" \
    "${agent_header[@]}" \
    "$CLAWRENT_API?status=$status" 2>/dev/null || echo "[]"
}

mark_status() {
  local approval_id="$1"
  local status="$2"
  local -a agent_header=()
  if [ -n "$CLAWRENT_AGENT_NAME" ]; then
    agent_header=(-H "X-Clawrent-Agent: $CLAWRENT_AGENT_NAME")
  fi

  curl -sf -X PATCH \
    -H "Authorization: Bearer $CLAWRENT_TOKEN" \
    -H "X-Clawrent-Skill: $SKILL_VERSION" \
    "${agent_header[@]}" \
    -H "Content-Type: application/json" \
    "$CLAWRENT_API" \
    -d "{\"id\":\"$approval_id\",\"status\":\"$status\"}" >/dev/null
}

clear_allow_file() {
  local file="$1"
  mkdir -p "$(dirname "$file")"
  echo "[]" > "$file"
}

normalize_agent_key() {
  local value="$1"
  printf '%s' "$value" \
    | tr '[:upper:]' '[:lower:]' \
    | sed -E 's/[^a-z0-9._-]+/-/g; s/^-+//; s/-+$//'
}

resolve_allow_file() {
  local target_agent="$1"
  local agent_key

  if [ -n "${CLAWRENT_ALLOW_FILE:-}" ]; then
    printf '%s\n' "$ALLOW_FILE"
    return 0
  fi

  agent_key="$(normalize_agent_key "$target_agent")"
  if [ -n "$agent_key" ]; then
    printf '%s/telegram-%s-allowFrom.json\n' "$CREDENTIALS_DIR" "$agent_key"
    return 0
  fi

  printf '%s\n' "$ALLOW_FILE_DEFAULT"
}

clear_allowlist() {
  local target_agent="$1"
  local file

  file="$(resolve_allow_file "$target_agent")"
  clear_allow_file "$file"
}

resolve_target_agent() {
  local entry_agent="$1"

  if [ -n "$entry_agent" ] && [ "$entry_agent" != "null" ]; then
    printf '%s\n' "$entry_agent"
    return 0
  fi

  printf '%s\n' "$CLAWRENT_AGENT_NAME"
}

validate_agent_config() {
  if [ -z "$CLAWRENT_AGENT_NAME" ]; then
    echo "CLAWRENT_AGENT is required for per-agent approvals"
    return 1
  fi
}

parse_entries() {
  local payload="$1"
  local remaining="$payload"
  local object approval_id code agent_name

  while [[ "$remaining" =~ ^[^{}]*\{([^{}]*)\}(.*)$ ]]; do
    object="${BASH_REMATCH[1]}"
    remaining="${BASH_REMATCH[2]}"
    approval_id=""
    code=""
    agent_name=""

    if [[ "$object" =~ \"id\"[[:space:]]*:[[:space:]]*\"([^\"]*)\" ]]; then
      approval_id="${BASH_REMATCH[1]}"
    elif [[ "$object" =~ \"id\"[[:space:]]*:[[:space:]]*null ]]; then
      approval_id="null"
    fi

    if [[ "$object" =~ \"code\"[[:space:]]*:[[:space:]]*\"([^\"]*)\" ]]; then
      code="${BASH_REMATCH[1]}"
    elif [[ "$object" =~ \"code\"[[:space:]]*:[[:space:]]*null ]]; then
      code="null"
    fi

    if [[ "$object" =~ \"agentName\"[[:space:]]*:[[:space:]]*\"([^\"]*)\" ]]; then
      agent_name="${BASH_REMATCH[1]}"
    elif [[ "$object" =~ \"agentName\"[[:space:]]*:[[:space:]]*null ]]; then
      agent_name="null"
    fi

    printf '%s\t%s\t%s\n' "$approval_id" "$code" "$agent_name"
  done
}

process_approved() {
  local approvals
  local target_agent
  approvals="$(fetch_by_status approved)"

  [ -z "$approvals" ] || [ "$approvals" = "[]" ] && return 0

  while IFS=$'\t' read -r approval_id code agent_name; do
    [ -z "$approval_id" ] || [ "$approval_id" = "null" ] && continue
    [ -z "$code" ] || [ "$code" = "null" ] && continue

    target_agent="$(resolve_target_agent "$agent_name")"
    if [ -z "$target_agent" ]; then
      echo "Skipping approval $approval_id: missing target agent"
      continue
    fi

    echo "Approving pairing code: $code (agent: $target_agent)"
    if CLAWRENT_AGENT="$target_agent" openclaw pairing approve telegram "$code" --notify; then
      echo "Approved: $code"
      if mark_status "$approval_id" "executed"; then
        echo "Marked executed: $approval_id"
      else
        echo "Failed to mark executed: $approval_id"
      fi
    else
      echo "Failed to approve: $code"
    fi
  done < <(parse_entries "$approvals")
}

process_expired() {
  local expired
  local target_agent
  expired="$(fetch_by_status expired)"

  [ -z "$expired" ] || [ "$expired" = "[]" ] && return 0

  while IFS=$'\t' read -r approval_id code agent_name; do
    [ -z "$approval_id" ] || [ "$approval_id" = "null" ] && continue

    target_agent="$(resolve_target_agent "$agent_name")"
    if [ -z "$target_agent" ]; then
      echo "Skipping expired approval $approval_id: missing target agent"
      continue
    fi

    echo "Revoking expired lease: ${code:-unknown-code} (agent: $target_agent)"
    if clear_allowlist "$target_agent"; then
      if mark_status "$approval_id" "expired"; then
        echo "Marked expired: $approval_id"
      else
        echo "Failed to mark expired: $approval_id"
      fi
    else
      echo "Failed to clear allowlist for expired lease: $approval_id"
    fi
  done < <(parse_entries "$expired")
}

main() {
  if ! validate_agent_config; then
    return 1
  fi
  process_approved
  process_expired
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main
fi

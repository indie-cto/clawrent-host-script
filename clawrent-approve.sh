#!/bin/bash
set -euo pipefail

CLAWRENT_API="${CLAWRENT_URL:-https://clawrent.com}/api/approvals"
HOME_DIR="${HOME:-/tmp}"
CREDENTIALS_DIR="${HOME_DIR}/.openclaw/credentials"
ALLOW_FILE_DEFAULT="${CREDENTIALS_DIR}/telegram-allowFrom.json"
ALLOW_FILE="${CLAWRENT_ALLOW_FILE:-${ALLOW_FILE_DEFAULT}}"
SKILL_VERSION="${CLAWRENT_SKILL_VERSION:-1.0.0}"

fetch_by_status() {
  local status="$1"
  curl -sf \
    -H "Authorization: Bearer $CLAWRENT_TOKEN" \
    -H "X-Clawrent-Skill: $SKILL_VERSION" \
    "$CLAWRENT_API?status=$status" 2>/dev/null || echo "[]"
}

mark_status() {
  local approval_id="$1"
  local status="$2"

  curl -sf -X PATCH \
    -H "Authorization: Bearer $CLAWRENT_TOKEN" \
    -H "X-Clawrent-Skill: $SKILL_VERSION" \
    -H "Content-Type: application/json" \
    "$CLAWRENT_API" \
    -d "{\"id\":\"$approval_id\",\"status\":\"$status\"}" >/dev/null
}

clear_allow_file() {
  local file="$1"
  mkdir -p "$(dirname "$file")"
  echo "[]" > "$file"
}

clear_allowlist() {
  local cleared file

  if [ -n "${CLAWRENT_ALLOW_FILE:-}" ]; then
    clear_allow_file "$ALLOW_FILE"
    return 0
  fi

  cleared=0
  for file in "${CREDENTIALS_DIR}"/telegram*-allowFrom.json; do
    [ -e "$file" ] || continue
    clear_allow_file "$file"
    cleared=1
  done

  if [ "$cleared" -eq 0 ]; then
    clear_allow_file "$ALLOW_FILE_DEFAULT"
  fi
}

parse_entries() {
  local payload="$1"
  local remaining="$payload"
  local object approval_id code

  while [[ "$remaining" =~ ^[^{}]*\{([^{}]*)\}(.*)$ ]]; do
    object="${BASH_REMATCH[1]}"
    remaining="${BASH_REMATCH[2]}"
    approval_id=""
    code=""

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

    printf '%s\t%s\n' "$approval_id" "$code"
  done
}

process_approved() {
  local approvals
  approvals="$(fetch_by_status approved)"

  [ -z "$approvals" ] || [ "$approvals" = "[]" ] && return 0

  while IFS=$'\t' read -r approval_id code; do
    [ -z "$approval_id" ] || [ "$approval_id" = "null" ] && continue
    [ -z "$code" ] || [ "$code" = "null" ] && continue

    echo "Approving pairing code: $code"
    if openclaw pairing approve telegram "$code" --notify; then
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
  expired="$(fetch_by_status expired)"

  [ -z "$expired" ] || [ "$expired" = "[]" ] && return 0

  while IFS=$'\t' read -r approval_id code; do
    [ -z "$approval_id" ] || [ "$approval_id" = "null" ] && continue

    echo "Revoking expired lease: ${code:-unknown-code}"
    if clear_allowlist; then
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

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  process_approved
  process_expired
fi

#!/usr/bin/env bash
set -euo pipefail

. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

env_name="${1:-}"
require_env_name "${env_name}"

if ! "${SCRIPT_DIR}/run-task.sh" "${env_name}" bin/tootctl settings registrations close; then
  cat >&2 <<MSG
could not close registrations with tootctl; the subcommand may not exist in this Mastodon version.
Sign in as the admin user and set Administration > Server settings > Registrations to
"Approval required for sign up" or "Registrations closed" before exposing the instance.
MSG
  exit 1
fi

log "registrations closed on ${env_name}"

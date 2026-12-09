#!/usr/bin/env bash
set -euo pipefail

. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

phase="${1:-all}"
timeout_seconds="${DELEGATION_TIMEOUT:-3600}"
interval_seconds="${DELEGATION_INTERVAL:-30}"
bootstrap_dir="${REPO_ROOT}/terragrunt/bootstrap"

require_tools terragrunt terraform aws jq dig

case "${phase}" in
  1 | 2 | all) ;;
  *) die "usage: bootstrap.sh [1|2|all]" ;;
esac

phase_one() {
  log "phase 1: creating the hosted zone for ${ROOT_DOMAIN}"
  (
    cd "${bootstrap_dir}/dns-zone"
    terragrunt run --backend-bootstrap --non-interactive -- apply -auto-approve
  )

  local name_servers
  name_servers="$(cd "${bootstrap_dir}/dns-zone" && terragrunt output -json name_servers | jq -r '.[]')"
  [ -n "${name_servers}" ] || die "could not read name_servers output of dns-zone"

  printf '\nCreate these NS records for %s in the parent DNS zone (give them to your mentor):\n\n' "${ROOT_DOMAIN}"
  printf '%s\n' "${name_servers}" | sed "s/^/  ${ROOT_DOMAIN}.  NS  /"
  printf '\n'

  if [ -t 0 ]; then
    read -r -p "Press Enter once the NS records have been added (or Ctrl+C to stop and re-run later): " _
  fi

  log "waiting for delegation of ${ROOT_DOMAIN} (timeout ${timeout_seconds}s)"
  local expected waited=0 seen found
  expected="$(printf '%s\n' "${name_servers}" | tr '[:upper:]' '[:lower:]' | sed 's/\.$//' | sort)"
  while [ "${waited}" -lt "${timeout_seconds}" ]; do
    seen="$(dig +short NS "${ROOT_DOMAIN}" @8.8.8.8 | tr '[:upper:]' '[:lower:]' | sed 's/\.$//' | sort)"
    found="$(comm -12 <(printf '%s\n' "${expected}") <(printf '%s\n' "${seen}") | wc -l | tr -d ' ')"
    if [ "${found}" -gt 0 ]; then
      log "delegation is live"
      return 0
    fi
    sleep "${interval_seconds}"
    waited=$((waited + interval_seconds))
  done
  die "delegation for ${ROOT_DOMAIN} not visible after ${timeout_seconds}s; add the NS records above and run: scripts/bootstrap.sh 2"
}

phase_two() {
  log "phase 2: applying the rest of bootstrap (ACM validation needs live delegation)"
  (
    cd "${bootstrap_dir}"
    terragrunt run --all --backend-bootstrap --non-interactive apply
  )
}

case "${phase}" in
  1) phase_one ;;
  2) phase_two ;;
  all)
    phase_one
    phase_two
    ;;
esac

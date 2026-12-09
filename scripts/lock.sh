#!/usr/bin/env bash
set -euo pipefail

. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

require_tools terragrunt terraform

export LOCK_PLATFORMS="-platform=linux_amd64 -platform=linux_arm64 -platform=darwin_arm64 -platform=darwin_amd64"

cd "${REPO_ROOT}/terragrunt"

terragrunt run --all --non-interactive --parallelism 4 -- init -backend=false -input=false

lock_unit() {
  local unit="$1" workdir
  workdir="$(find "${unit}/.terragrunt-cache" -type d -name .terraform -not -path '*/.terraform/*' -prune -print 2> /dev/null | head -n1)"
  [ -n "${workdir}" ] || return 0
  workdir="$(dirname "${workdir}")"
  (cd "${workdir}" && terraform providers lock ${LOCK_PLATFORMS} > /dev/null)
  cp "${workdir}/.terraform.lock.hcl" "${unit}/.terraform.lock.hcl"
  printf 'updated %s/.terraform.lock.hcl\n' "${unit}" >&2
}
export -f lock_unit

find . -name terragrunt.hcl -not -path './_catalog/*' -not -path '*/.terragrunt-cache/*' -exec dirname {} \; \
  | xargs -n1 -P 4 bash -c 'lock_unit "$0"'

#!/usr/bin/env bash
set -euo pipefail

. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

env_name="${1:-}"
require_env_name "${env_name}"
require_tools terragrunt terraform aws

cd "${REPO_ROOT}/terragrunt/environments/${env_name}"
log "applying environment ${env_name}"
terragrunt run --all --non-interactive apply

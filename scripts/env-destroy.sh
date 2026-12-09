#!/usr/bin/env bash
set -euo pipefail

. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

env_name="${1:-}"
assume_yes=""
purge_secrets=false
shift || true
for arg in "$@"; do
  case "${arg}" in
    --yes) assume_yes="--yes" ;;
    --purge-secrets) purge_secrets=true ;;
    *) die "usage: env-destroy.sh <env> [--yes] [--purge-secrets]" ;;
  esac
done
require_env_name "${env_name}"
require_tools terragrunt terraform aws

if [ "${env_name}" = "prod" ]; then
  [ -t 0 ] || die "destroying prod requires an interactive terminal"
  read -r -p "This destroys the PRODUCTION environment. Type 'prod' to continue: " answer
  [ "${answer}" = "prod" ] || die "aborted"
elif [ "${assume_yes}" != "--yes" ]; then
  [ -t 0 ] || die "non-interactive destroy requires --yes"
  read -r -p "Destroy environment ${env_name}? [y/N] " answer
  case "${answer}" in
    y | Y | yes) ;;
    *) die "aborted" ;;
  esac
fi

cd "${REPO_ROOT}/terragrunt/environments/${env_name}"
log "destroying environment ${env_name}"
terragrunt run --all --non-interactive destroy

if [ "${purge_secrets}" = true ]; then
  [ "${env_name}" = "dev" ] || die "--purge-secrets is only allowed for dev"
  aws secretsmanager list-secrets --include-planned-deletion \
    --filters "Key=name,Values=${PROJECT_SHORT}/dev/" \
    --query 'SecretList[?DeletedDate!=`null`].ARN' --output text \
    | tr '\t' '\n' | while read -r arn; do
      [ -n "${arn}" ] || continue
      aws secretsmanager delete-secret --secret-id "${arn}" --force-delete-without-recovery > /dev/null
      log "purged ${arn}"
    done
fi

#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
PROJECT_FILE="${REPO_ROOT}/terragrunt/project.hcl"

hcl_local() {
  sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*\"\(.*\)\".*/\1/p" "${PROJECT_FILE}" | head -n1
}

PROJECT_SHORT="${PROJECT_SHORT:-$(hcl_local project_short)}"
AWS_ACCOUNT_ID="${AWS_ACCOUNT_ID:-$(hcl_local aws_account_id)}"
AWS_REGION="${AWS_REGION:-$(hcl_local aws_region)}"
ROOT_DOMAIN="${ROOT_DOMAIN:-$(hcl_local root_domain)}"
export AWS_DEFAULT_REGION="${AWS_REGION}"
export AWS_PAGER=""

log() {
  printf '[%s] %s\n' "$(date -u +%H:%M:%S)" "$*" >&2
}

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

require_env_name() {
  case "${1:-}" in
    dev | prod) ;;
    *) die "environment must be dev or prod" ;;
  esac
}

require_tools() {
  local tool
  for tool in "$@"; do
    command -v "${tool}" > /dev/null 2>&1 || die "missing required tool: ${tool}"
  done
}

region_short() {
  case "${AWS_REGION}" in
    us-east-1) printf use1 ;;
    us-east-2) printf use2 ;;
    us-west-1) printf usw1 ;;
    us-west-2) printf usw2 ;;
    ca-central-1) printf cac1 ;;
    sa-east-1) printf sae1 ;;
    eu-west-1) printf euw1 ;;
    eu-west-2) printf euw2 ;;
    eu-west-3) printf euw3 ;;
    eu-central-1) printf euc1 ;;
    eu-north-1) printf eun1 ;;
    eu-south-1) printf eus1 ;;
    ap-south-1) printf aps1 ;;
    ap-southeast-1) printf apse1 ;;
    ap-southeast-2) printf apse2 ;;
    ap-northeast-1) printf apne1 ;;
    ap-northeast-2) printf apne2 ;;
    *) printf '%s' "${AWS_REGION//-/}" ;;
  esac
}

env_prefix() {
  printf '%s-%s-%s' "${PROJECT_SHORT}" "$1" "$(region_short)"
}

env_cluster() {
  printf '%s-ecs' "$(env_prefix "$1")"
}

ecr_registry() {
  printf '%s.dkr.ecr.%s.amazonaws.com' "${AWS_ACCOUNT_ID}" "${AWS_REGION}"
}

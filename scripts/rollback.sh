#!/usr/bin/env bash
set -euo pipefail

. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

env_name="${1:-}"
spec="${2:-previous}"
require_env_name "${env_name}"
require_tools aws jq

prefix="$(env_prefix "${env_name}")"
cluster="$(env_cluster "${env_name}")"
services=(web streaming sidekiq sidekiq-scheduler)

cat >&2 <<MSG
WARNING: this rolls services back to older task definitions only.
Database migrations that were already applied are NOT reverted.
See docs/runbook.md#rollback-after-migrations before continuing in production.
MSG

task_family() {
  local arn="${1##*/}"
  printf '%s' "${arn%:*}"
}

definitions_of() {
  aws ecs list-task-definitions --family-prefix "$1" --status ACTIVE --sort DESC --max-items 100 \
    --query 'taskDefinitionArns' --output json | jq -r --arg f "$1" '.[] | select(test(":task-definition/" + $f + ":[0-9]+$"))'
}

target_for() {
  local name="$1" current family candidate
  current="$(aws ecs describe-services --cluster "${cluster}" --services "${prefix}-${name}" \
    --query 'services[0].taskDefinition' --output text)"
  family="$(task_family "${current}")"
  case "${spec}" in
    previous)
      definitions_of "${family}" | awk -v cur="${current}" 'found { print; exit } $0 == cur { found = 1 }'
      ;;
    recorded)
      aws ssm get-parameter --name "/${PROJECT_SHORT}/${env_name}/deploy/${name}/previous" \
        --query Parameter.Value --output text
      ;;
    sha:*)
      local tag="${spec#sha:}"
      for candidate in $(definitions_of "${family}"); do
        if aws ecs describe-task-definition --task-definition "${candidate}" \
          --query 'taskDefinition.containerDefinitions[].image' --output text | grep -q ":${tag}\$"; then
          printf '%s' "${candidate}"
          return 0
        fi
      done
      ;;
    *)
      die "revision spec must be previous, recorded or sha:<tag>"
      ;;
  esac
}

set_target() {
  printf -v "target_${1//-/_}" '%s' "$2"
}

get_target() {
  local var="target_${1//-/_}"
  printf '%s' "${!var}"
}

for name in "${services[@]}"; do
  set_target "${name}" "$(target_for "${name}")"
  [ -n "$(get_target "${name}")" ] || die "${name}: no rollback target found for spec ${spec}"
  log "${name}: rolling back to $(get_target "${name}")"
done

for name in "${services[@]}"; do
  aws ecs update-service --cluster "${cluster}" --service "${prefix}-${name}" \
    --task-definition "$(get_target "${name}")" > /dev/null
  aws ecs wait services-stable --cluster "${cluster}" --services "${prefix}-${name}" \
    || die "${name}: service did not become stable after rollback"
  active="$(aws ecs describe-services --cluster "${cluster}" --services "${prefix}-${name}" \
    --query "services[0].deployments[?status=='PRIMARY']|[0].taskDefinition" --output text)"
  [ "${active}" = "$(get_target "${name}")" ] || die "${name}: primary deployment is ${active}"
  log "${name}: rolled back"
done

log "rollback finished"

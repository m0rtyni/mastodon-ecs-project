#!/usr/bin/env bash
set -euo pipefail

. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

env_name="${1:-}"
require_env_name "${env_name}"
shift
[ "$#" -gt 0 ] || die "usage: run-task.sh <env> <command...>"
require_tools aws jq

prefix="$(env_prefix "${env_name}")"
cluster="$(env_cluster "${env_name}")"
family="${TASK_FAMILY:-${prefix}-migrate}"
container="${TASK_CONTAINER:-migrate}"
log_group="/ecs/${prefix}/migrations"
timeout_seconds="${TASK_TIMEOUT:-1800}"

network="$(aws ecs describe-services --cluster "${cluster}" --services "${prefix}-web" \
  --query 'services[0].networkConfiguration' --output json)"
[ "${network}" != "null" ] || die "could not read network configuration of ${prefix}-web"

overrides="$(jq -n --arg name "${container}" --arg extra "${ONE_OFF_ENV:-}" '
  {containerOverrides: [{
    name: $name,
    command: $ARGS.positional,
    environment: ($extra | split(" ") | map(select(length > 0) | {name: (split("=")[0]), value: (split("=")[1:] | join("="))}))
  }]}' --args -- "$@")"

log "running one-off task ${family}: $*"
run_output="$(aws ecs run-task \
  --cluster "${cluster}" \
  --task-definition "${family}" \
  --network-configuration "${network}" \
  --capacity-provider-strategy "capacityProvider=${prefix}-ondemand,weight=1" \
  --overrides "${overrides}" \
  --count 1 \
  --started-by "${STARTED_BY:-run-task.sh}" \
  --output json)"

task_arn="$(jq -r '.tasks[0].taskArn // empty' <<< "${run_output}")"
if [ -z "${task_arn}" ]; then
  jq -r '.failures[]? | "\(.arn // "-"): \(.reason) \(.detail // "")"' <<< "${run_output}" >&2
  die "run-task did not start a task"
fi
task_id="${task_arn##*/}"
log "task ${task_id} started"

waited=0
while true; do
  status="$(aws ecs describe-tasks --cluster "${cluster}" --tasks "${task_arn}" --query 'tasks[0].lastStatus' --output text)"
  [ "${status}" = "STOPPED" ] && break
  if [ "${waited}" -ge "${timeout_seconds}" ]; then
    aws ecs stop-task --cluster "${cluster}" --task "${task_arn}" --reason "run-task.sh timeout" > /dev/null
    die "task ${task_id} did not finish within ${timeout_seconds}s and was stopped"
  fi
  sleep 10
  waited=$((waited + 10))
done

description="$(aws ecs describe-tasks --cluster "${cluster}" --tasks "${task_arn}" --output json)"
exit_code="$(jq -r --arg c "${container}" '.tasks[0].containers[] | select(.name == $c) | .exitCode // "none"' <<< "${description}")"
stopped_reason="$(jq -r '.tasks[0].stoppedReason // ""' <<< "${description}")"

log_stream="${container}/${container}/${task_id}"
aws logs get-log-events --log-group-name "${log_group}" --log-stream-name "${log_stream}" \
  --limit 60 --query 'events[].message' --output text 2> /dev/null | tr '\t' '\n' | tail -n 60 >&2 || true

if [ "${exit_code}" != "0" ]; then
  die "task ${task_id} finished with exit code ${exit_code} (${stopped_reason})"
fi
log "task ${task_id} finished successfully"

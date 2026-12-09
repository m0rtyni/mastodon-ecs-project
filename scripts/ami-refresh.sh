#!/usr/bin/env bash
set -euo pipefail

. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

env_name="${1:-}"
require_env_name "${env_name}"
require_tools aws jq

prefix="$(env_prefix "${env_name}")"
parameter="/aws/service/ecs/optimized-ami/amazon-linux-2023/recommended/image_id"
timeout_seconds="${REFRESH_TIMEOUT:-5400}"

latest_ami="$(aws ssm get-parameter --name "${parameter}" --query Parameter.Value --output text)"
log "latest ECS optimized AMI: ${latest_ami}"

refresh_group() {
  local group="$1" instance_ids outdated status waited=0 refresh_id
  local -a ids
  instance_ids="$(aws autoscaling describe-auto-scaling-groups --auto-scaling-group-names "${group}" \
    --query 'AutoScalingGroups[0].Instances[].InstanceId' --output text)"
  if [ -z "${instance_ids}" ] || [ "${instance_ids}" = "None" ]; then
    log "${group}: no running instances, nothing to refresh"
    return 0
  fi

  read -r -a ids <<< "${instance_ids}"
  outdated="$(aws ec2 describe-instances --instance-ids "${ids[@]}" \
    --query "Reservations[].Instances[?ImageId!='${latest_ami}'].InstanceId[]" --output text)"
  if [ -z "${outdated}" ]; then
    log "${group}: all instances already run ${latest_ami}"
    return 0
  fi

  status="$(aws autoscaling describe-instance-refreshes --auto-scaling-group-name "${group}" \
    --query "InstanceRefreshes[?Status=='Pending'||Status=='InProgress'||Status=='Cancelling']|[0].Status" --output text)"
  if [ -n "${status}" ] && [ "${status}" != "None" ]; then
    log "${group}: an instance refresh is already ${status}, skipping"
    return 0
  fi

  refresh_id="$(aws autoscaling start-instance-refresh --auto-scaling-group-name "${group}" --strategy Rolling \
    --preferences '{"MinHealthyPercentage":100,"MaxHealthyPercentage":200,"InstanceWarmup":300,"ScaleInProtectedInstances":"Refresh","SkipMatching":false}' \
    --query InstanceRefreshId --output text)"
  log "${group}: started instance refresh ${refresh_id}"

  while true; do
    status="$(aws autoscaling describe-instance-refreshes --auto-scaling-group-name "${group}" \
      --instance-refresh-ids "${refresh_id}" --query 'InstanceRefreshes[0].Status' --output text)"
    case "${status}" in
      Successful)
        log "${group}: refresh successful"
        return 0
        ;;
      Failed | Cancelled | RollbackSuccessful | RollbackFailed)
        die "${group}: instance refresh ended as ${status}"
        ;;
    esac
    [ "${waited}" -lt "${timeout_seconds}" ] || die "${group}: refresh did not finish within ${timeout_seconds}s"
    sleep 30
    waited=$((waited + 30))
  done
}

refresh_group "${prefix}-ecs-spot"
refresh_group "${prefix}-ecs-ondemand"

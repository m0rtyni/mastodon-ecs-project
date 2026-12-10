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
require_tools terragrunt terraform aws jq

if [ "${purge_secrets}" = true ]; then
  [ "${env_name}" = "dev" ] || die "--purge-secrets is only allowed for dev"
fi

account="$(aws sts get-caller-identity --query Account --output text)"
[ "${account}" = "${AWS_ACCOUNT_ID}" ] || die "unexpected AWS account: ${account}"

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

prefix="$(env_prefix "${env_name}")"
cluster="$(env_cluster "${env_name}")"

prepare_ecs() {
  local cluster_status services service service_name targets target
  local provider provider_data status deadline

  cluster_status="$(aws ecs describe-clusters \
    --clusters "${cluster}" \
    --query 'clusters[0].status' \
    --output text)"

  if [ "${cluster_status}" = "None" ] || [ "${cluster_status}" = "INACTIVE" ]; then
    log "ECS cluster already absent"
    return
  fi

  log "suspending ECS service autoscaling"

  targets="$(aws application-autoscaling describe-scalable-targets \
    --service-namespace ecs --output json)"

  while IFS= read -r target; do
    [ -n "${target}" ] || continue

    aws application-autoscaling register-scalable-target \
      --service-namespace ecs \
      --resource-id "${target}" \
      --scalable-dimension ecs:service:DesiredCount \
      --suspended-state \
        DynamicScalingInSuspended=true,DynamicScalingOutSuspended=true,ScheduledScalingSuspended=true \
      > /dev/null
  done < <(jq -r --arg prefix "service/${cluster}/" \
    '.ScalableTargets[].ResourceId | select(startswith($prefix))' \
    <<< "${targets}")

  log "stopping ECS services"

  services="$(aws ecs list-services \
    --cluster "${cluster}" \
    --query 'serviceArns' --output json)"

  while IFS= read -r service; do
    [ -n "${service}" ] || continue
    service_name="${service##*/}"

    aws ecs update-service \
      --cluster "${cluster}" \
      --service "${service_name}" \
      --desired-count 0 > /dev/null

    aws ecs wait services-stable \
      --cluster "${cluster}" \
      --services "${service_name}"

    log "stopped ${service_name}"
  done < <(jq -r '.[]' <<< "${services}")

  log "disabling ECS capacity provider managed scaling"

  for provider in "${prefix}-ondemand" "${prefix}-spot"; do
    provider_data="$(aws ecs describe-capacity-providers \
      --capacity-providers "${provider}" \
      --output json)"

    status="$(jq -r '.capacityProviders[0].status // "MISSING"' \
      <<< "${provider_data}")"

    [ "${status}" = "ACTIVE" ] || continue

    aws ecs update-capacity-provider \
      --name "${provider}" \
      --auto-scaling-group-provider \
        'managedScaling={status=DISABLED},managedTerminationProtection=DISABLED' \
      > /dev/null

    deadline=$((SECONDS + 600))

    while true; do
      status="$(aws ecs describe-capacity-providers \
        --capacity-providers "${provider}" \
        --query 'capacityProviders[0].updateStatus' \
        --output text)"

      case "${status}" in
        UPDATE_COMPLETE | None) break ;;
        UPDATE_FAILED) die "capacity provider update failed: ${provider}" ;;
      esac

      [ "${SECONDS}" -lt "${deadline}" ] \
        || die "capacity provider update timed out: ${provider}"

      sleep 10
    done
  done
}

prepare_asg() {
  local groups group instances instance deadline count

  groups="$(aws autoscaling describe-auto-scaling-groups \
    --output json)"

  while IFS= read -r group; do
    [ -n "${group}" ] || continue

    log "scaling down ${group}"

    aws autoscaling update-auto-scaling-group \
      --auto-scaling-group-name "${group}" \
      --min-size 0 \
      --max-size 0 \
      --desired-capacity 0 \
      --no-new-instances-protected-from-scale-in

    instances="$(aws autoscaling describe-auto-scaling-groups \
      --auto-scaling-group-names "${group}" \
      --query 'AutoScalingGroups[].Instances[?ProtectedFromScaleIn==`true`].InstanceId' \
      --output json)"

    while IFS= read -r instance; do
      [ -n "${instance}" ] || continue

      aws autoscaling set-instance-protection \
        --auto-scaling-group-name "${group}" \
        --instance-ids "${instance}" \
        --no-protected-from-scale-in
    done < <(jq -r 'flatten[]' <<< "${instances}")

    deadline=$((SECONDS + 1200))

    while true; do
      count="$(aws autoscaling describe-auto-scaling-groups \
        --auto-scaling-group-names "${group}" \
        --query 'length(AutoScalingGroups[].Instances[])' \
        --output text)"

      [ "${count}" = "0" ] && break

      [ "${SECONDS}" -lt "${deadline}" ] \
        || die "ASG scale-down timed out: ${group}"

      sleep 15
    done

    log "ASG empty: ${group}"

  done < <(jq -r --arg prefix "${prefix}-ecs-" '
    .AutoScalingGroups[].AutoScalingGroupName |
    select(
      startswith($prefix + "ondemand-") or
      startswith($prefix + "spot-") or
      . == ($prefix + "ondemand") or
      . == ($prefix + "spot")
    )
  ' <<< "${groups}")
}

wait_for_empty_cluster() {
  local status active draining deadline

  deadline=$((SECONDS + 600))

  while true; do
    status="$(aws ecs describe-clusters \
      --clusters "${cluster}" \
      --query 'clusters[0].status' \
      --output text)"

    case "${status}" in
      None | INACTIVE) return ;;
    esac

    active="$(aws ecs list-container-instances \
      --cluster "${cluster}" \
      --status ACTIVE \
      --query 'length(containerInstanceArns)' \
      --output text)"

    draining="$(aws ecs list-container-instances \
      --cluster "${cluster}" \
      --status DRAINING \
      --query 'length(containerInstanceArns)' \
      --output text)"

    if [ "${active}" = "0" ] && [ "${draining}" = "0" ]; then
      log "ECS cluster is empty"
      return
    fi

    [ "${SECONDS}" -lt "${deadline}" ] \
      || die "ECS cluster did not become empty"

    sleep 15
  done
}

prepare_ecs
prepare_asg
wait_for_empty_cluster

cd "${REPO_ROOT}/terragrunt/environments/${env_name}"

log "destroying environment ${env_name}"
terragrunt run --all --non-interactive destroy

if [ "${purge_secrets}" = true ]; then
  aws secretsmanager list-secrets --include-planned-deletion \
    --filters "Key=name,Values=${PROJECT_SHORT}/dev/" \
    --query 'SecretList[?DeletedDate!=`null`].ARN' --output text \
    | tr '\t' '\n' | while read -r arn; do
      [ -n "${arn}" ] || continue
      aws secretsmanager delete-secret \
        --secret-id "${arn}" \
        --force-delete-without-recovery > /dev/null
      log "purged ${arn}"
    done
fi

log "environment ${env_name} destroyed"

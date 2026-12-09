#!/usr/bin/env bash
set -euo pipefail

. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

env_name=""
image_tag=""
first_deploy=false
for arg in "$@"; do
  case "${arg}" in
    --first-deploy) first_deploy=true ;;
    *)
      if [ -z "${env_name}" ]; then
        env_name="${arg}"
      elif [ -z "${image_tag}" ]; then
        image_tag="${arg}"
      else
        die "usage: deploy.sh <env> <image-tag> [--first-deploy]"
      fi
      ;;
  esac
done

require_env_name "${env_name}"
[ -n "${image_tag}" ] || die "usage: deploy.sh <env> <image-tag> [--first-deploy]"
require_tools aws jq

prefix="$(env_prefix "${env_name}")"
cluster="$(env_cluster "${env_name}")"
registry="$(ecr_registry)"
app_image="${registry}/${PROJECT_SHORT}-mastodon:${image_tag}"
streaming_image="${registry}/${PROJECT_SHORT}-mastodon-streaming:${image_tag}"
update_order=(web streaming sidekiq sidekiq-scheduler)
first_deploy_state="/${PROJECT_SHORT}/${env_name}/deploy/first-deploy-state"
autoscaled_services=(web streaming sidekiq)
declare -A original_desired
declare -A original_scaling

set_arn() {
  printf -v "arn_${1//-/_}" '%s' "$2"
}

get_arn() {
  local var="arn_${1//-/_}"
  printf '%s' "${!var}"
}

for repo in "${PROJECT_SHORT}-mastodon" "${PROJECT_SHORT}-mastodon-streaming"; do
  aws ecr describe-images --repository-name "${repo}" --image-ids "imageTag=${image_tag}" > /dev/null 2>&1 \
    || die "image ${repo}:${image_tag} does not exist in ECR"
done

image_for() {
  if [ "$1" = "streaming" ]; then
    printf '%s' "${streaming_image}"
  else
    printf '%s' "${app_image}"
  fi
}

current_definition() {
  if [ "$1" = "migrate" ]; then
    aws ecs describe-task-definition --task-definition "${prefix}-migrate" --query 'taskDefinition.taskDefinitionArn' --output text
  else
    aws ecs describe-services --cluster "${cluster}" --services "${prefix}-$1" --query 'services[0].taskDefinition' --output text
  fi
}

register_revision() {
  local name="$1" container image current document
  container="$name"
  image="$(image_for "${name}")"
  current="$(current_definition "${name}")"
  [ -n "${current}" ] && [ "${current}" != "None" ] || die "cannot find a task definition for ${name}"
  document="$(aws ecs describe-task-definition --task-definition "${current}" --query taskDefinition --output json)"

  if jq -e --arg c "${container}" --arg i "${image}" '.containerDefinitions[] | select(.name == $c) | select(.image == $i)' <<< "${document}" > /dev/null; then
    log "${name}: already on ${image}"
    set_arn "${name}" "${current}"
    return 0
  fi

  local registered
  registered="$(jq --arg c "${container}" --arg i "${image}" '
    del(.taskDefinitionArn, .revision, .status, .requiresAttributes, .compatibilities, .registeredAt, .registeredBy, .deregisteredAt)
    | .containerDefinitions |= map(if .name == $c then .image = $i else . end)' <<< "${document}")"
  set_arn "${name}" "$(aws ecs register-task-definition --cli-input-json "${registered}" --query 'taskDefinition.taskDefinitionArn' --output text)"
  log "${name}: registered $(get_arn "${name}")"

  aws ssm put-parameter --name "/${PROJECT_SHORT}/${env_name}/deploy/${name}/previous" --type String --overwrite \
    --value "${current}" > /dev/null 2>&1 || log "warning: could not record the previous revision of ${name} in SSM"
}

save_first_deploy_state() {
  local services scaling state

  services="$(aws ecs describe-services \
    --cluster "${cluster}" \
    --services "${update_order[@]/#/${prefix}-}" \
    --query 'services[].{name:serviceName,desired:desiredCount}' \
    --output json)"

  scaling="$(aws application-autoscaling describe-scalable-targets \
    --service-namespace ecs \
    --resource-ids "${autoscaled_services[@]/#/service/${cluster}/${prefix}-}" \
    --output json)"

  state="$(jq -n \
    --argjson services "${services}" \
    --argjson scaling "${scaling}" \
    '{services: $services, scaling: $scaling.ScalableTargets}')"

  aws ssm put-parameter \
    --name "${first_deploy_state}" \
    --type String \
    --value "${state}" --overwrite > /dev/null

  log "first deploy: original service state saved"
}

load_first_deploy_state() {
  local state name

  state="$(aws ssm get-parameter \
    --name "${first_deploy_state}" \
    --query 'Parameter.Value' \
    --output text 2>&1)" || {
    if [[ "${state}" == *ParameterNotFound* ]]; then
      return 1
    fi
    die "cannot read first deploy state: ${state}"
  }

  if [ "${state}" = "completed" ]; then
    return 1
  fi

  for name in "${update_order[@]}"; do
    original_desired["${name}"]="$(jq -er \
      --arg n "${prefix}-${name}" \
      '.services[] | select(.name == $n) | .desired' \
      <<< "${state}")" || die "invalid saved first deploy state"
  done

  for name in "${autoscaled_services[@]}"; do
    original_scaling["${name}"]="$(jq -ce \
      --arg r "service/${cluster}/${prefix}-${name}" \
      '.scaling[] | select(.ResourceId == $r) | .SuspendedState' \
      <<< "${state}")" || die "invalid saved first deploy state"
  done

  log "first deploy: original service state loaded"
}

suspend_first_deploy_scaling() {
  local name

  for name in "${autoscaled_services[@]}"; do
    aws application-autoscaling register-scalable-target \
      --service-namespace ecs \
      --resource-id "service/${cluster}/${prefix}-${name}" \
      --scalable-dimension ecs:service:DesiredCount \
      --suspended-state \
        DynamicScalingInSuspended=true,DynamicScalingOutSuspended=true,ScheduledScalingSuspended=true \
      > /dev/null

    log "${name}: autoscaling suspended"
  done
}

stop_first_deploy_services() {
  local name

  for name in "${update_order[@]}"; do
    aws ecs update-service \
      --cluster "${cluster}" \
      --service "${prefix}-${name}" \
      --desired-count 0 > /dev/null

    log "${name}: desired count set to 0"
  done

  aws ecs wait services-stable \
    --cluster "${cluster}" \
    --services "${update_order[@]/#/${prefix}-}" \
    || die "first deploy: services did not stop"

  log "first deploy: all services stopped"
}

restore_first_deploy_scaling() {
  local name

  for name in "${autoscaled_services[@]}"; do
    aws application-autoscaling register-scalable-target \
      --service-namespace ecs \
      --resource-id "service/${cluster}/${prefix}-${name}" \
      --scalable-dimension ecs:service:DesiredCount \
      --suspended-state "${original_scaling[${name}]}" \
      > /dev/null

    log "${name}: original autoscaling state restored"
  done
}

wait_for_service() {
  local name="$1" expected="$2" state active deployment
  local deadline=$((SECONDS + 900))

  aws ecs wait services-stable --cluster "${cluster}" --services "${prefix}-${name}" \
    || die "${name}: service did not become stable"

  while true; do
    deployment="$(aws ecs describe-services \
      --cluster "${cluster}" \
      --services "${prefix}-${name}" \
      --query "services[0].deployments[?status=='PRIMARY']|[0]" \
      --output json)"

    state="$(jq -r '.rolloutState' <<< "${deployment}")"
    active="$(jq -r '.taskDefinition' <<< "${deployment}")"

    [ "${active}" = "${expected}" ] \
      || die "${name}: primary deployment is ${active}, expected ${expected} (rolled back?)"

    case "${state}" in
      COMPLETED)
        log "${name}: rollout COMPLETED"
        return 0
        ;;
      FAILED)
        die "${name}: rollout FAILED"
        ;;
      IN_PROGRESS)
        ;;
      *)
        die "${name}: unexpected rollout state ${state}"
        ;;
    esac

    [ "${SECONDS}" -lt "${deadline}" ] \
      || die "${name}: rollout timeout"

    sleep 10
  done
}

log "step 1/4: registering task definition revisions for ${image_tag}"
for name in web streaming sidekiq sidekiq-scheduler migrate; do
  register_revision "${name}"
done

if [ "${first_deploy}" = "true" ]; then
  log "first deploy: preparing services"

  if ! load_first_deploy_state; then
    save_first_deploy_state
    load_first_deploy_state
  fi

  suspend_first_deploy_scaling
  stop_first_deploy_services

  log "step 2/4: running full database migration"
  ONE_OFF_ENV="" "${SCRIPT_DIR}/run-task.sh" "${env_name}" bundle exec rails db:migrate

  log "initializing database seed data"
  ONE_OFF_ENV="" "${SCRIPT_DIR}/run-task.sh" "${env_name}" bundle exec rails db:seed

else
  log "step 2/4: running schema migrations (post-deployment migrations skipped)"
  ONE_OFF_ENV="SKIP_POST_DEPLOYMENT_MIGRATIONS=true" "${SCRIPT_DIR}/run-task.sh" "${env_name}" bundle exec rails db:migrate
fi

log "step 3/4: updating services"
for name in "${update_order[@]}"; do
  if [ "${first_deploy}" = "true" ]; then
    aws ecs update-service \
      --cluster "${cluster}" \
      --service "${prefix}-${name}" \
      --task-definition "$(get_arn "${name}")" \
      --desired-count "${original_desired[${name}]}" > /dev/null
  else
    aws ecs update-service \
      --cluster "${cluster}" \
      --service "${prefix}-${name}" \
      --task-definition "$(get_arn "${name}")" > /dev/null
  fi

  wait_for_service "${name}" "$(get_arn "${name}")"
done

if [ "${first_deploy}" = "true" ]; then
  log "step 4/4: finalizing first deployment"

  restore_first_deploy_scaling
  "${SCRIPT_DIR}/harden-registration.sh" "${env_name}"

  aws ssm put-parameter \
    --name "${first_deploy_state}" \
    --type String --overwrite \
    --value "completed" > /dev/null
else
  log "step 4/4: running post-deployment migrations"
  "${SCRIPT_DIR}/run-task.sh" "${env_name}" bundle exec rails db:migrate
fi

log "deploy of ${image_tag} to ${env_name} finished"

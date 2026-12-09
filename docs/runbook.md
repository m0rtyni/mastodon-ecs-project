# Runbook

Every CloudWatch alarm description links to a section here. Each section follows the same shape: what the alarm means, how to confirm it, how to fix it.

Conventions used below: `<env>` is `dev` or `prod`, `<prefix>` is `<project_short>-<env>-<region code>`, for example `masto-dev-use1`, the ECS cluster is `<prefix>-ecs`, services are `<prefix>-web|streaming|sidekiq|sidekiq-scheduler`, log groups are `/ecs/<prefix>/<service>` and `/ecs/<prefix>/migrations`. Set `AWS_REGION` and credentials for the target account first.

Quick triage for any page:

```bash
aws ecs describe-services --cluster <prefix>-ecs --services <prefix>-web <prefix>-streaming <prefix>-sidekiq <prefix>-sidekiq-scheduler \
  --query 'services[].{name:serviceName,desired:desiredCount,running:runningCount,pending:pendingCount,rollout:deployments[0].rolloutState}'
```

CloudWatch dashboard `<prefix>-overview` shows the same picture graphically; Logs Insights saved queries are under the `<prefix>/` folder.

## ALB 5xx errors

**Meaning.** The load balancer or the targets returned more 5xx responses than the threshold in the evaluation window.

**Diagnose.**
1. Dashboard: is the spike `HTTPCode_ELB_5XX` (ALB itself, usually no healthy targets) or `HTTPCode_Target_5XX` (Mastodon returned the error)?
2. Logs Insights query `<prefix>/errors-by-service` on `/ecs/<prefix>/web` for stack traces.
3. Check whether a deployment started just before the alarm: `aws ecs describe-services` rollout state.
4. Check RDS and Redis alarms; database saturation shows up as web 5xx first.

**Fix.**
- Recent deployment: run `scripts/rollback.sh <env>` (see [Deployment failed rollback](#deployment-failed-rollback) and [Rollback after migrations](#rollback-after-migrations)).
- Database connection exhaustion: see [RDS connections](#rds-connections).
- No healthy targets: see [Unhealthy targets](#unhealthy-targets).
- Otherwise scale web: `aws ecs update-service --cluster <prefix>-ecs --service <prefix>-web --desired-count <n>`; the autoscaling policy will take over again after its cooldown.

## ALB high latency

**Meaning.** p95 `TargetResponseTime` is above the threshold.

**Diagnose.**
1. Dashboard: compare ALB latency with web CPU and memory and with RDS CPU.
2. Logs Insights `<prefix>/slow-requests` on the web log group.
3. Check whether Sidekiq is saturating RDS (queue latency alarm firing together).

**Fix.**
- Web CPU above 70 percent: raise `services.web.max_count` in `environments/<env>/env.hcl` and apply, or temporarily raise desired count.
- RDS CPU high: see [RDS CPU](#rds-cpu).
- Heavy background load competing with the web tier: scale sidekiq down or move to its own capacity until the backlog drains.

## Unhealthy targets

**Meaning.** One or more targets in the web or streaming target group are failing health checks.

**Diagnose.**
```bash
aws elbv2 describe-target-health --target-group-arn <arn>
```
The ARN is in the `alb` unit outputs (`terragrunt output` in `environments/<env>/alb`). Health checks are `/health` on port 3000 for web and `/api/v1/streaming/health` on port 4000 for streaming.

Look at the container logs of the unhealthy task. Typical causes: failed boot after a bad secret or config change, database or Redis unreachable (security group or failover), out-of-memory kill.

**Fix.**
- Bad release: roll back.
- Single wedged task: `aws ecs stop-task --cluster <prefix>-ecs --task <id>`; the service replaces it.
- Secret problem: re-run `scripts/generate-secrets.sh <env>` only for missing keys (never `--force` on a live environment, see [ADR-0005](adr/0005-secrets-and-smtp-credentials.md)), then force a new deployment.

## Tasks below desired

**Meaning.** `RunningTaskCount` is below `DesiredTaskCount` for a service. Tasks are crashing, cannot be placed, or are being replaced slowly.

**Diagnose.**
```bash
aws ecs describe-services --cluster <prefix>-ecs --services <prefix>-<service> --query 'services[0].events[:10]'
aws ecs list-tasks --cluster <prefix>-ecs --service-name <prefix>-<service> --desired-status STOPPED
aws ecs describe-tasks --cluster <prefix>-ecs --tasks <arn> --query 'tasks[].{reason:stoppedReason,containers:containers[].{n:name,code:exitCode,r:reason}}'
```
Common messages: `no container instance met all of its requirements` (capacity), `RESOURCE:ENI` (ENI trunking not active or ENI limit hit, see [ADR-0002](adr/0002-ecs-on-ec2-awsvpc-eni-trunking.md)), `CannotPullContainerError` (ECR permissions or tag missing), `Essential container exited` (application crash, read the logs).

**Fix.** Capacity: check [Tasks stuck pending](#tasks-stuck-pending). Crash: roll back or fix the config. Image pull: confirm the tag exists in ECR with `aws ecr describe-images`.

## Tasks stuck pending

**Meaning.** Tasks have been in PENDING longer than the configured threshold. The cluster has no room and the capacity provider has not yet added an instance, or instances cannot join.

**Diagnose.**
1. Service events as above.
2. ASG activity: `aws autoscaling describe-scaling-activities --auto-scaling-group-name <prefix>-ecs-ondemand` (and `-spot`). Look for `InsufficientInstanceCapacity`, Spot capacity errors, launch template failures.
3. Container instances registered: `aws ecs list-container-instances --cluster <prefix>-ecs`. If the ASG has instances but the cluster does not, check the instance's `/var/log/ecs/ecs-agent.log` through SSM Session Manager.

**Fix.**
- Spot shortage: the capacity provider strategy falls back to On-Demand; raise `ecs_ondemand.max` or reduce the Spot weight temporarily.
- Instances not registering: check NAT or VPC endpoint reachability and the instance profile; refresh the instances with `scripts/ami-refresh.sh <env>`.
- ASG at max: raise `max` in `env.hcl` and apply.

## Sidekiq queue latency

**Meaning.** The custom metric `Mastodon/Sidekiq` `QueueLatency` for the `default` or `push` queue exceeded the threshold: jobs wait too long.

**Diagnose.**
1. Dashboard widget "Sidekiq queue latency and size".
2. Sidekiq logs: `/ecs/<prefix>/sidekiq`, query `<prefix>/sidekiq-errors`.
3. Is sidekiq running its desired count? Are tasks on Spot and recently interrupted? See [Spot interruption](#spot-interruption).
4. Is RDS CPU or connections elevated?

**Fix.**
- Scale out: raise desired count of `<prefix>-sidekiq`; the autoscaling policy targets queue size but reacts with a delay.
- Stuck jobs due to an external dependency (SMTP, remote servers): wait or drain retries from the Sidekiq web UI through `scripts/run-task.sh <env> bundle exec rails runner '...'`.
- If the metrics Lambda is the problem, see [Sidekiq metrics Lambda failing](#sidekiq-metrics-lambda-failing).

## Sidekiq scheduler down

**Meaning.** `sidekiq-scheduler` has no running task. Scheduled jobs (feed cleanup, refresh of trends, backups of scheduled statuses) stop. Exactly one task must run; never scale it above 1 or scheduled jobs fire twice.

**Diagnose.** `aws ecs describe-services` for `<prefix>-sidekiq-scheduler`, then stopped tasks and logs as in [Tasks below desired](#tasks-below-desired).

**Fix.** Fix the cause, then `aws ecs update-service --cluster <prefix>-ecs --service <prefix>-sidekiq-scheduler --desired-count 1 --force-new-deployment`. Scheduler runs on On-Demand capacity only, so a Spot interruption is not the cause.

## Redis memory or evictions

**Meaning.** ElastiCache memory is above 80 percent or any key was evicted. The parameter group uses `maxmemory-policy noeviction` so Sidekiq queues are never silently dropped; at 100 percent writes fail instead (see [ADR-0003](adr/0003-capacity-providers-spot-and-placement.md)).

**Diagnose.**
1. Dashboard: `DatabaseMemoryUsagePercentage`, `Evictions`, `CurrConnections`.
2. Is a queue growing without bound (dead or retry set)? The `QueueSize` metric shows it.
3. Cache growth from timelines is normal; queue growth is not.

**Fix.**
- Backlog: scale sidekiq (see [Sidekiq queue latency](#sidekiq-queue-latency)), then clear dead jobs that are no longer useful.
- Steady growth: raise `redis.node_type` in `env.hcl` and apply. Node type changes cause a short interruption in dev; in prod the replica fails over.

## RDS CPU

**Meaning.** Database CPU is above the threshold.

**Diagnose.** Performance Insights (enabled in prod) top SQL; the dashboard widget for `CPUUtilization` and `DatabaseConnections`. Check for a running migration (`/ecs/<prefix>/migrations`) or a heavy Sidekiq backlog.

**Fix.** Wait for migrations to finish; reduce Sidekiq concurrency by lowering the sidekiq desired count; if load is sustained, raise `rds.instance_class` and apply (in prod this triggers a Multi-AZ failover during the modification window, plan it).

## RDS free storage

**Meaning.** Free storage is below the threshold.

**Diagnose.** Dashboard `FreeStorageSpace`; `aws rds describe-db-instances` for allocated and max storage. Large tables are usually `statuses`, `media_attachments`, `notifications`.

**Fix.** Storage autoscaling is enabled up to `rds.max_allocated_storage`; raise that value and apply if the ceiling is near. Run `tootctl` cleanup tasks with `scripts/run-task.sh <env> bin/tootctl statuses remove --days 90` to reclaim space. Never delete data without a fresh snapshot.

## RDS connections

**Meaning.** `DatabaseConnections` is above the threshold (80 dev, 350 prod).

**Diagnose.** Sum of web threads, sidekiq threads and migration tasks: each task opens `DB_POOL` connections. A scale-out of web or sidekiq multiplies connections.

**Fix.** Reduce desired counts or `DB_POOL` per service in `env.hcl`, or raise the instance class (more `max_connections`). Do not raise the parameter group `max_connections` beyond what instance memory supports.

## SES reputation

**Meaning.** Bounce or complaint rate is above the alarm threshold. SES may pause sending when the account-level rate gets worse.

**Diagnose.** SES console reputation dashboard, the `<prefix>-ses` configuration set CloudWatch metrics, Mastodon sidekiq `mailers` queue logs.

**Fix.** Find the offending recipients (suppression list under SES), remove dead addresses, check that SPF, DKIM, and DMARC records still validate (`aws ses get-identity-dkim-attributes`). While the account is in the SES sandbox only verified recipients work, which is expected for a test environment.

## Spot interruption

**Meaning.** EventBridge saw an EC2 Spot interruption notice or an ECS Spot-related task stop in the account. The event is account-wide, so confirm it belongs to this cluster.

**Diagnose.** Event details contain the instance ID; match it to the ASG `<prefix>-ecs-spot`. ECS drains the instance (managed termination protection plus draining) and reschedules tasks.

**Fix.** Normally none: confirm tasks returned to desired count. If interruptions are frequent, widen `ecs_spot.instance_types` in `env.hcl` so price-capacity-optimized has more pools, or lower the Spot weight.

## Unexpected task termination

**Meaning.** EventBridge reported a task that stopped for a reason other than a normal deployment or scale-in (OOM, essential container exit, failed health check, host failure).

**Diagnose.** The event payload carries `stoppedReason` and container exit codes. Exit code 137 means OOM kill: compare `memory` in `env.hcl` with the dashboard memory widget. Read the container logs around the stop time with Logs Insights.

**Fix.** OOM: raise the service memory and apply. Crash loop: roll back the last release. Host failure: confirm the ASG replaced the instance.

## Deployment failed rollback

**Meaning.** The ECS deployment circuit breaker marked a rollout failed and ECS rolled the service back to the last steady task definition (or the pipeline run failed).

**Diagnose.** GitHub Actions run for the `app` workflow: which step failed (migration, service rollout, smoke test). Service events for the failure reason. The pre-deploy migration log is in `/ecs/<prefix>/migrations`.

**Fix.**
- Failure before the rollout (build, scan, pre-deploy migration): nothing is running the new version; fix and re-run.
- Failure during the rollout: ECS already rolled back; the service runs the previous revision. Fix forward and redeploy a new SHA tag (image tags are immutable).
- If the services are on a bad revision regardless: `scripts/rollback.sh <env>` or the `rollback` GitHub workflow with a target SHA.

## Rollback after migrations

Rolling back services does not revert database migrations. Mastodon migrations are split by ADR-0001 so that this is safe in the normal case:

1. Pre-deploy `db:migrate` runs with `SKIP_POST_DEPLOYMENT_MIGRATIONS=true`: only additive, backward-compatible changes.
2. Services roll to the new version.
3. Post-deploy migrations (the destructive ones such as dropping columns) run only after the rollout and smoke tests succeeded.

Consequences:
- A failure before step 3 can always be rolled back to the previous image; the older code works with the additive schema.
- After step 3 ran, rolling back the image can break because dropped columns are gone. Restore from the pre-deploy snapshot (`aws rds restore-db-instance-to-point-in-time` or from the automated backup) into a new instance, swap the endpoint, and treat it as a data-loss decision with the owner.

Before every production release confirm a recent automated backup exists, and take a manual snapshot if the release contains a post-deploy migration: `aws rds create-db-snapshot --db-instance-identifier <prefix>-postgres --db-snapshot-identifier <prefix>-pre-<sha>`.

## Sidekiq metrics Lambda failing

**Meaning.** The `<prefix>-sidekiq-metrics` function that publishes queue latency and size to CloudWatch is erroring, so the Sidekiq latency alarms go to missing data and the autoscaling signal is stale.

**Diagnose.** CloudWatch log group `/aws/lambda/<prefix>-sidekiq-metrics`. Typical errors: timeout connecting to Redis (security group from the Lambda group to Redis on 6379, or the function is not in the private subnets), TLS failure, `AUTH` problems if the Redis auth setup changed.

**Fix.** Restore the security group rule or VPC config through Terraform (`terragrunt apply` in `environments/<env>/monitoring/sidekiq-metrics` and the `sg` unit next to it). Then invoke once to verify:

```bash
aws lambda invoke --function-name <prefix>-sidekiq-metrics /dev/stdout
```

## Other recurring procedures

**Run a one-off Rails command** (console-style tasks, tootctl):
```bash
scripts/run-task.sh <env> bin/tootctl --help
```

**Refresh ECS container instances to the latest AMI** with zero downtime: run the `ami-refresh` workflow or `scripts/ami-refresh.sh <env>`. Managed termination protection and draining keep tasks running while instances are replaced one batch at a time.

**Rotate secrets.** `SECRET_KEY_BASE`, `OTP_SECRET`, and the encryption keys are generate-once values. Rotating them invalidates sessions or encrypted data; do it only deliberately. The SES SMTP credential can be rotated by recreating the access key on the `<prefix>-ses-smtp` IAM user and re-running `scripts/generate-secrets.sh <env>`.

**LOCAL_DOMAIN never changes.** It is part of every actor identity and signature in the fediverse; changing it breaks federation permanently (see [ADR-0004](adr/0004-dns-tls-in-bootstrap.md)).

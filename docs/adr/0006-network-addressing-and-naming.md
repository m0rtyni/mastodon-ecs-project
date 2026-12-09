# ADR-0006: Network addressing, resource naming and unit layout

Status: accepted

## Context

The organisation's knowledge base fixes three conventions that this project follows: VPC address space is allocated in /16 blocks with ten second-octet slots per environment, resource names carry the region code, and security groups live next to the service they protect instead of in a shared folder. These choices were adopted after a first draft deviated from them.

## Decision

- **CIDR slots.** Environments are ordered from least to most production-like. With two environments, `dev` gets `10.0.0.0/16` (slot 0) and `prod` gets `10.10.0.0/16` (slot 1). A second VPC in an environment would take the next second octet (`10.1.0.0/16` for dev), so the ten-slot gap keeps later environments from being renumbered. The CIDR is a value in `env.hcl`; the VPC template only defines subnet sizing.
- **Naming.** Every environment resource starts with `<project_short>-<env>-<region code>` (for example `masto-prod-use1`) followed by the component, such as `-ecs`, `-alb`, `-redis`. The region code is derived from `aws_region` in `project.hcl` and mirrored by `region_short` in `scripts/lib.sh`, so scripts, IAM policies and Terraform agree on one prefix. Account-level resources (state bucket, ECR, GitHub roles) carry only the project short name because they are not regional per environment.
- **Security groups.** `rds/sg`, `redis/sg`, `monitoring/sidekiq-metrics/sg`, `ecs/cluster/sg-nodes` and `ecs/cluster/sg-tasks` are units next to the service that owns them. The ECS node and task groups sit under the cluster because they are shared by the node groups and by all services respectively. Dependencies on shared units such as `vpc` and `alb` are anchored on the environment folder instead of fragile relative paths.

## Consequences

- Moving a unit changes its state key, which is free before the first apply and requires `moved` blocks or state surgery afterwards.
- Changing `aws_region` changes every prefix and therefore every resource name, so the region must be chosen before the first apply.
- Secrets use the `<project_short>/<env>/<workload>_env_vars` pattern with a 7 day recovery window in dev and 30 days in prod. The dev window means destroyed secrets keep their names reserved for a week; `scripts/env-destroy.sh dev --purge-secrets` clears them on purpose.
- Lambda functions that only publish periodic metrics disable asynchronous retries so a failed run is not repeated twice by the platform.

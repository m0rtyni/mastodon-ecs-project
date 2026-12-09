# ADR-0001: Mastodon deployment sequence with split database migrations

Status: accepted

## Context

Mastodon ships two kinds of Rails migrations. Regular migrations only add structure that the running version can ignore. Post-deployment migrations (`db/post_migrate`) remove or rewrite structure the previous version still reads. Running both at once on a live cluster breaks old tasks while the new ones are still rolling out. The `SKIP_POST_DEPLOYMENT_MIGRATIONS` variable is honoured only by `rails db:migrate` and exists to make zero-downtime upgrades possible. Each release's notes state whether a given upgrade needs this procedure.

The platform runs several task types (web, streaming, Sidekiq, Sidekiq scheduler) from the same image tag. During a rolling deployment two image versions run side by side for several minutes.

## Decision

The pipeline deploys in four ordered steps, implemented in `scripts/deploy.sh` and invoked by `.github/workflows/app.yml`:

1. Register new task definition revisions for every service and the one-off migration task definition.
2. Run the migration task once with `SKIP_POST_DEPLOYMENT_MIGRATIONS=true bundle exec rails db:migrate`, wait for it to stop and fail the pipeline unless the essential container exits with code 0.
3. Update web, streaming, Sidekiq and Sidekiq scheduler to the new revisions and wait for each service to reach a steady state with rollout state `COMPLETED`.
4. Run the migration task again without the skip variable so the post-deployment migrations execute only after no old task is left.

The migration runs as a standalone ECS task (family `<prefix>-migrate`, own log group `/ecs/<prefix>/migrations`) and never inside a long-lived service, so exactly one process migrates and its exit code is observable.

## Consequences

- Old and new application versions both work against the database for the whole rollout window, so the circuit breaker can roll the services back automatically.
- A failed step 2 stops the pipeline before any service changes. A failed step 4 leaves the new version serving traffic and is repeatable because Rails migrations are idempotent.
- Rolling back application code after step 4 is not safe by itself. The rollback procedure in `docs/runbook.md#rollback-after-migrations` covers restoring the database from a snapshot or point in time.
- The deploy takes one extra ECS task start (about a minute) per environment.

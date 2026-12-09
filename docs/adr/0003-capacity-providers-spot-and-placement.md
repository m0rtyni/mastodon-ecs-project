# ADR-0003: Two capacity providers, Spot for Sidekiq, spread and binpack placement

Status: accepted

## Context

Web and streaming serve interactive traffic and hold long-lived WebSocket and SSE connections. Sidekiq processes retryable background jobs. The Sidekiq scheduler must run as exactly one process. Redis holds the Sidekiq queues, so the cache must never evict keys.

## Decision

- Two Auto Scaling Groups, each behind its own capacity provider: `<prefix>-ondemand` and `<prefix>-spot`. Both use managed scaling (target capacity 100), managed termination protection and managed instance draining. The Spot group is a mixed-instances policy over five equivalent 2 vCPU / 8 GiB types with the `price-capacity-optimized` strategy.
- `web`, `streaming` and `sidekiq-scheduler` run on the On-Demand provider only. `sidekiq` uses weight 4 on Spot and 1 on On-Demand with base 0, so it stays up if Spot capacity disappears but is normally cheap.
- Sidekiq jobs are retried by Sidekiq when a Spot interruption kills a worker, and the two-minute interruption notice plus managed draining lets in-flight jobs finish or requeue. Interactive services would drop client connections on interruption, so they never use Spot.
- Placement strategy for every service: `spread` over `attribute:ecs.availability-zone`, then `binpack` over `memory`. Spread keeps replicas in different zones, binpack packs tasks onto fewer instances so managed scaling can release empty nodes.
- ElastiCache runs with `maxmemory-policy noeviction`. A full Redis rejects writes loudly, which alarms, instead of silently dropping queued Sidekiq jobs.
- The scheduler service uses `deployment_minimum_healthy_percent = 0` and `deployment_maximum_percent = 100` so ECS stops the old task before starting the new one and two schedulers never overlap.

## Consequences

- Spot saves roughly 60 to 70 percent on the worker fleet. Interruptions are reported through EventBridge for information only.
- Scale-in cannot terminate an instance that still runs tasks. This is why the AMI refresh workflow relies on managed draining and `ScaleInProtectedInstances = Refresh`.
- Binpack on memory means a memory-heavy task can force a new node earlier than CPU alone would.

# Mastodon on ECS (EC2) with Terragrunt

Production-style Mastodon deployment on AWS: ECS on EC2 (On-Demand plus Spot capacity providers), RDS PostgreSQL, ElastiCache (Valkey), S3 plus CloudFront for media, SES for mail, ALB with ACM certificates, CloudWatch monitoring, and GitHub Actions pipelines authenticated by OIDC. Everything is Terraform modules driven by Terragrunt, with two environments (`dev`, `prod`) that differ only by parameters.

**Status:** AWS bootstrap and development infrastructure have been successfully deployed. Application secrets have been generated. Application deployment, CI/CD verification, and production environment testing are in progress.

## Architecture

Diagram source: [docs/architecture.drawio](docs/architecture.drawio) (open in draw.io / diagrams.net).

```mermaid
flowchart LR
  user[Users and fediverse] --> alb[ALB 443]
  user --> cf[CloudFront media]
  cf --> s3[(S3 media)]
  alb -->|default| web[web]
  alb -->|/api/v1/streaming| streaming[streaming]
  subgraph ecs[ECS cluster on EC2]
    web
    streaming
    sidekiq
    scheduler[sidekiq-scheduler]
    asg1[ASG On-Demand]
    asg2[ASG Spot]
  end
  web --> rds[(RDS PostgreSQL)]
  web --> redis[(ElastiCache Valkey)]
  sidekiq --> rds
  sidekiq --> redis
  sidekiq --> ses[SES]
  web --> s3
  gha[GitHub Actions OIDC] --> ecs
  cw[CloudWatch alarms] --> sns[SNS email]
```

## Repository layout

```
terragrunt/
  project.hcl             the only file a new user edits (account, domain, repo, emails)
  root.hcl                remote state, generated provider and backend, default tags
  bootstrap/              applied once per account: state bucket, DNS zone, ACM, ECR, OIDC roles, budget
  environments/{dev,prod}/
    env.hcl               the single knob per environment (sizes, counts, retention, thresholds)
    <unit>/terragrunt.hcl one unit per component, thin leaves
  _catalog/
    envcommon/            shared unit definitions (module source, version, inputs)
    modules/              the few custom modules (no official module exists)
app/                      Mastodon image: Dockerfile, streaming Dockerfile, pinned version
lambda/sidekiq-metrics/   publishes Sidekiq queue latency and size to CloudWatch
scripts/                  preflight, bootstrap, deploy, rollback, smoke test, secrets, AMI refresh
.github/workflows/        infra plan/apply, app build and deploy, rollback, AMI refresh
docs/                     runbook, ADRs, architecture diagram
```

dev and prod use identical unit trees and identical leaf files. Behaviour differences are values in `environments/<env>/env.hcl` (network size, NAT per AZ, Multi-AZ RDS, instance sizes, retention, deletion protection, flow logs, alarm thresholds).

Registry modules are from `terraform-aws-modules` (vpc, security-group, alb, rds, elasticache, s3-bucket, cloudfront, ecr, ecs, autoscaling, iam, acm, route53, secrets-manager, sns, cloudwatch, eventbridge, lambda, kms where used). Custom modules exist only where no official one exists: `aws-data`, `budgets`, `ses-domain`, `ecs-account-settings`, `cloudwatch-dashboard`.

## Prerequisites

- AWS account with an administrator principal for the one-time bootstrap (SSO profile or access keys in your shell). Nothing else uses static keys.
- Tools pinned in [.mise.toml](.mise.toml): Terraform 1.15.1, Terragrunt 1.2.2, tflint. With mise: `mise install`.
- Also required locally: `aws` CLI v2, `jq`, `dig`, `openssl`, `docker` (only if you build images locally).
- A GitHub repository for this code (for the pipelines) with Actions enabled.
- A parent DNS zone you can add NS records to (your mentor or DNS admin), for the delegated subdomain.

## Configure

Edit only [terragrunt/project.hcl](terragrunt/project.hcl):

| Key | Meaning |
| --- | --- |
| `project`, `project_short` | Naming. `project_short` prefixes every resource (`masto-dev-use1-...`: project, environment, region code) and the state bucket |
| `owner` | `Owner` tag |
| `aws_account_id`, `aws_region` | Target account and region (provider is restricted to this account) |
| `github_repository` | `org/repo` allowed to assume the OIDC roles |
| `root_domain` | The delegated zone, for example `mastodon.example.com`. Hostnames: `social.<root>` (prod), `dev-social.<root>` (dev), plus `*-media` for the CDN |
| `alert_emails` | Receive budget and alarm notifications (each address must confirm the SNS subscription mail) |
| `monthly_budget_usd` | Account budget; default 300 covers dev plus headroom. Raise to about 800 if prod also runs |

The Mastodon version lives in [app/MASTODON_VERSION](app/MASTODON_VERSION).

Then run the preflight, which fails fast on placeholders, missing tools, and wrong credentials:

```bash
make preflight
```

## Deploy from zero

1. **Bootstrap (once per account, local admin credentials).**
   ```bash
   make bootstrap
   ```
   Phase 1 creates the state bucket and the Route 53 zone and prints the NS records. Send them to the owner of the parent zone (see "DNS records for the mentor"). The script waits until the delegation is visible, then phase 2 creates ACM certificates (DNS validated), ECR repositories, the GitHub OIDC provider and roles, the ECS account settings, and the budget. If the delegation takes longer, re-run `scripts/bootstrap.sh 2` later.

2. **Set GitHub configuration.** Repository variables: `AWS_ACCOUNT_ID`, `AWS_REGION`, `PROJECT_SHORT`, `DEV_DOMAIN`, `PROD_DOMAIN` (`DEV_DOMAIN` is `dev-social.<root>`, `PROD_DOMAIN` is `social.<root>`). Create GitHub Environments `dev` and `prod`; add required reviewers on `prod`.

3. **Apply the environment.**
   ```bash
   make dev
   ```
   This runs `terragrunt run --all apply` for `environments/dev`. Services start with a public bootstrap image and without populated secrets, so they do not become healthy yet; that is expected at this point.

4. **Generate secrets once.**
   ```bash
   make secrets-dev
   ```
   Creates the Mastodon secret keys (SECRET_KEY_BASE, VAPID keys, encryption keys) and derives the SES SMTP password. Values go straight into Secrets Manager; they never touch Terraform state or the repository. Do not re-run with `--force` on a live environment.

5. **First deploy.** Push to `main` (or run the `app` workflow). The pipeline builds the image once, scans it, pushes it tagged with the git SHA, runs pre-deploy migrations, rolls the services, runs post-deploy migrations, and smoke-tests the result. To do the first deploy from your machine instead: `scripts/deploy.sh dev <git-sha-tag> --first-deploy`.

6. **Create the admin user and close registrations.**
   ```bash
   scripts/run-task.sh dev bin/tootctl accounts create admin --email you@example.com --confirmed --role Owner
   scripts/harden-registration.sh dev
   ```

7. **Repeat for prod** after dev is healthy: `make prod`, `make secrets-prod`, then deploy through the pipeline (approval on the `prod` environment).

Every deploy after bootstrap is driven from GitHub Actions; bootstrap itself is never run in CI because it needs local administrator credentials.

## CI/CD

| Workflow | Trigger | What it does |
| --- | --- | --- |
| `infra-pr` | Pull request touching `terragrunt/**` | fmt check, validate, tflint, Trivy config scan, plan with a PR comment (read-only plan role) |
| `infra-apply` | Push to `main` | Applies dev automatically; applies prod after approval on the `prod` environment; concurrency groups prevent parallel applies |
| `app` | Push to `main` under `app/**`, or manual | hadolint, buildx build, Trivy image scan, push git-SHA tag to ECR, deploy dev, then prod after approval. The same image digest is promoted; nothing is rebuilt per environment |
| `rollback` | Manual | Rolls an environment to `previous`, the last `recorded` good revision, or `sha:<git-sha>` |
| `ami-refresh` | Weekly and manual | Instance refresh of the ECS nodes onto the latest ECS-optimized AMI with managed draining |

Security properties: GitHub OIDC only (no long-lived keys); separate roles for plan, apply (dev and prod separately) and application build and deploy, each trust-scoped by repository and `sub` claim; every third-party action pinned by commit SHA; least-privilege inline policies for the application roles.

## Deploy and rollback

Deploy: merge to `main`. For a hand-run deploy of an existing image: `scripts/deploy.sh <env> <tag>`.

Rollback of the services:

```bash
scripts/rollback.sh <env> previous
scripts/rollback.sh <env> recorded
scripts/rollback.sh <env> sha:<git-sha>
```

or the `rollback` workflow. Rolling back does not undo database migrations; read [Rollback after migrations](docs/runbook.md#rollback-after-migrations) and [ADR-0001](docs/adr/0001-migration-deployment-sequence.md) first. Infrastructure rollback is a revert commit through the normal PR pipeline.

## DNS records for the mentor

The only manual DNS action is delegating the subdomain once. Everything else (ACM validation, DKIM, MAIL FROM, DMARC, the `social` and `social-media` records) is created automatically inside the delegated Route 53 zone.

After phase 1 of bootstrap, read the name servers:

```bash
cd terragrunt/bootstrap/dns-zone && terragrunt output name_servers
```

Create in the parent zone:

| Name | Type | Value |
| --- | --- | --- |
| `<root_domain>` | NS | the four name servers printed above (one record set with four values) |

If the parent zone cannot delegate and must hold the records itself, the fallback is to copy individual records out of the Route 53 zone: ACM validation CNAMEs, the three SES DKIM CNAMEs (`terragrunt output dkim_records` in `environments/<env>/ses`), the MAIL FROM MX and SPF TXT, and A/AAAA aliases for the web and media hostnames. Delegation is far less work and is the recommended path.

## Cost estimate

Rough monthly cost in us-east-1, on-demand prices at the time of writing, running 24/7. These are manual estimates, not AWS Pricing Calculator output; data transfer and request-driven charges vary widely with traffic.

| Item | dev | prod |
| --- | --- | --- |
| ECS nodes (dev: 1 On-Demand `m6i.large` plus 1 Spot; prod: 2 On-Demand plus 2 Spot) | 95 | 200 |
| NAT gateways (dev 1, prod 3) plus data processing | 40 | 110 |
| Application Load Balancer | 22 | 28 |
| RDS PostgreSQL (dev `db.t4g.micro` single-AZ; prod `db.t4g.medium` Multi-AZ, 50 GB) | 15 | 110 |
| ElastiCache Valkey (dev 1 x `cache.t4g.micro`; prod 2 x `cache.t4g.small`) | 12 | 47 |
| Public IPv4 addresses (NAT and ALB) | 18 | 30 |
| CloudFront, S3, ECR, Route 53 | 8 | 20 |
| CloudWatch logs, metrics, alarms, dashboard, Container Insights, flow logs | 20 | 45 |
| Secrets Manager, SES, Lambda, SNS | 3 | 5 |
| Total | about 230 | about 595 |

The largest levers: NAT gateways (set `single_nat_gateway = true` in prod to save about 66), ECS node count, RDS Multi-AZ, and Container Insights. Scale dev to zero when idle by setting `ecs_ondemand.min_size`, `ecs_spot.min_size` and service counts to 0 and applying, or destroy it with `make destroy-dev` and re-create it later (secrets keep a 7-day recovery window in dev, so their names stay reserved; to recreate immediately run `scripts/env-destroy.sh dev --yes --purge-secrets`, which force-deletes the dev secrets that are pending deletion).

## Operations

- Alarms (ALB 5xx and p95 latency, unhealthy hosts, tasks below desired and stuck pending, Sidekiq queue latency for `default` and `push`, scheduler down, Redis memory and evictions, RDS CPU, storage and connections, SES bounce and complaint, Spot interruptions, unexpected task stops and failed deployments) publish to the SNS topic `<prefix>-alerts`, which emails `alert_emails`. Each alarm description links to a section of the [runbook](docs/runbook.md).
- Dashboard `<prefix>-overview` per environment; Logs Insights saved queries per service.
- Log retention 7 days (dev) and 30 days (prod). VPC flow logs only in prod. ALB and CloudFront access logs go to an S3 bucket with lifecycle expiry.

Decisions are recorded in [docs/adr](docs/adr):

1. [Migration deployment sequence](docs/adr/0001-migration-deployment-sequence.md)
2. [ECS on EC2 with awsvpc and ENI trunking](docs/adr/0002-ecs-on-ec2-awsvpc-eni-trunking.md)
3. [Capacity providers, Spot, placement, and Redis noeviction](docs/adr/0003-capacity-providers-spot-and-placement.md)
4. [DNS and TLS in bootstrap, LOCAL_DOMAIN immutability](docs/adr/0004-dns-tls-in-bootstrap.md)
5. [Secrets and SES SMTP credentials](docs/adr/0005-secrets-and-smtp-credentials.md)
6. [Network addressing, resource naming and unit layout](docs/adr/0006-network-addressing-and-naming.md)

## Important: LOCAL_DOMAIN is permanent

`LOCAL_DOMAIN` is baked into every account identifier and signed activity this server publishes. Changing it after the server has talked to the fediverse orphans every account and breaks federation for good. It is set from `web_domain` in `env.hcl`; pick the final hostname before the first deploy. Use `WEB_DOMAIN` only if you ever need the web UI on a different host than the identity domain. Details in [ADR-0004](docs/adr/0004-dns-tls-in-bootstrap.md).

## Validation without AWS

```bash
make validate
```

Initializes every unit without a backend and runs `terraform validate` with mock dependency outputs. This needs no AWS credentials and is what the PR pipeline runs. `make lock` regenerates `.terraform.lock.hcl` for linux and macOS (amd64 and arm64); commit those files, never `.terragrunt-cache`.

## Optional tasks status

Not implemented: WAF, OpenSearch, Graviton nodes, k6 load tests, and other extras from the optional list. The layout leaves room for each as another unit under `environments/<env>/`.

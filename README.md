# Mastodon on ECS (EC2) with Terragrunt

Production-style deployment of Mastodon 5.0.0 on AWS using Terraform, Terragrunt and GitHub Actions. The project provides two parameterized environments (`dev` and `prod`), automated infrastructure provisioning, container delivery, database migrations, monitoring and operational workflows.

**Status:** Bootstrap, DEV and PROD infrastructure, application deployment and monitoring have been successfully tested. All five CI/CD workflows have been exercised; environment-specific coverage and limitations are listed below. This is an educational deployment, not a production readiness certification.

## Architecture

Diagram source: [docs/architecture.drawio](docs/architecture.drawio).

```mermaid
flowchart LR
  users[Users and Fediverse] --> alb[ALB / HTTPS]
  users --> cf[CloudFront]
  cf --> s3[(S3 media)]
  alb --> web
  alb -->|/api/v1/streaming| streaming
  subgraph ecs[ECS on EC2]
    web[Web]
    streaming[Streaming]
    sidekiq[Sidekiq]
    scheduler[Sidekiq Scheduler]
    migrate[Migration tasks]
    capacity[On-Demand and Spot capacity providers]
  end
  web --> rds[(RDS PostgreSQL)]
  web --> redis[(ElastiCache Valkey)]
  streaming --> redis
  sidekiq --> rds
  sidekiq --> redis
  sidekiq --> ses[SES]
  web --> s3
  gha[GitHub Actions / OIDC] --> ecs
  ecs --> cw[CloudWatch]
  cw --> sns[SNS email]
```

- **Networking:** isolated VPCs, public ALB and NAT gateways, private application and data subnets, security groups and VPC endpoints where configured.
- **Compute:** ECS on EC2 with Auto Scaling Groups, On-Demand and Spot capacity providers, service autoscaling and managed draining.
- **Data:** PostgreSQL 17, Valkey 8, private S3 media storage and CloudFront with origin access control.
- **Security:** ACM TLS, Route 53 DNS, Secrets Manager, immutable ECR image tags, GitHub OIDC and separate CI/CD roles.
- **Observability:** CloudWatch logs, dashboards, alarms, Sidekiq queue metrics and SNS notifications.

## Environments

The same Terragrunt unit structure is reused for both environments. Differences are defined in `terragrunt/environments/<env>/env.hcl`.

| Configuration | DEV | PROD |
| --- | --- | --- |
| Availability Zones | 2 | 3 |
| NAT gateways | 1 | 3 |
| EC2 On-Demand | `m7i-flex.large` | `m7i-flex.large` |
| EC2 Spot | `m7i-flex.large`, `c7i-flex.large` | Same |
| Web / Streaming / Sidekiq tasks | 1 / 1 / 1 | 2 / 2 / 2 |
| Scheduler tasks | 1 | 1 |
| RDS (tested configuration) | `db.t4g.micro`, Single-AZ | `db.t4g.micro`, Single-AZ |
| RDS backup retention (tested) | 1 day | 1 day |
| Valkey | 1 × `cache.t4g.micro` | 2 × `cache.t4g.small` |
| Application log retention | 7 days | 30 days |
| VPC flow logs | Disabled | Enabled |

The tested configuration was adapted to AWS Free Plan restrictions. PROD originally targeted a larger Multi-AZ RDS instance and longer backup retention; these settings should be reconsidered for an unrestricted production account.

## Repository layout

```text
terragrunt/
  project.hcl             Account, region, domain and project settings
  root.hcl                Remote state, provider configuration and tags
  bootstrap/              State, DNS, ACM, ECR, IAM/OIDC and budget
  environments/{dev,prod}/ Environment parameters and infrastructure units
  _catalog/
    envcommon/            Shared Terragrunt definitions
    modules/              Custom Terraform modules
app/                      Dockerfiles and pinned Mastodon version
lambda/sidekiq-metrics/   Sidekiq queue metric collector
scripts/                  Deployment, secrets, validation and operations
.github/workflows/        CI/CD workflows
docs/                    Architecture, runbook and ADRs
```

Infrastructure primarily uses versioned `terraform-aws-modules` registry modules, with custom modules for project-specific requirements.

## Prerequisites and configuration

- AWS account with administrator credentials for local bootstrap, AWS CLI v2 and a GitHub repository with Actions enabled.
- GitHub CLI (`gh`) authenticated via `gh auth login` to run workflows from the terminal.
- Terraform and Terragrunt versions pinned in [.mise.toml](.mise.toml); install with `mise install`.
- Bash, Git, Make, jq, dig, curl, Python 3 and OpenSSL. Docker is required only for local image builds.
- A domain or delegated subdomain whose parent DNS records can be managed.

Configure [terragrunt/project.hcl](terragrunt/project.hcl): project name, owner, AWS account and region, GitHub repository and OIDC repository identity, root domain, alert email and monthly budget. Only AWS region `us-east-1` is supported. The tested budget was USD 50; it is an alert threshold, not a spending cap.

Set the `ALERT_EMAIL` environment variable for local infrastructure operations. Configure the following GitHub repository variables: `AWS_ACCOUNT_ID`, `AWS_REGION`, `PROJECT_SHORT`, `DEV_DOMAIN`, `PROD_DOMAIN`. Add the `ALERT_EMAIL` repository secret and create GitHub Environments `dev` and `prod`, with required reviewers for PROD.

Hostnames follow `dev-social.<root_domain>` and `social.<root_domain>`, with corresponding `-media` hostnames. The tested root domain was `mastodon-ecs.run.place`.

## Deployment

### 1. Bootstrap

```bash
make preflight
make bootstrap
```

Bootstrap creates the remote state bucket and Route 53 zone, then waits for DNS delegation before provisioning ACM certificates, ECR repositories, IAM/OIDC roles, ECS account settings and the budget. Add the four Route 53 NS records to the parent zone. If delegation takes longer, resume with `scripts/bootstrap.sh 2`.

Ensure parent CAA restrictions permit ACM certificate issuance. DNS validation and environment records are managed through Terraform. Bootstrap is performed locally, not by the environment CI/CD pipeline.

### 2. Provision infrastructure

```bash
gh workflow run infra-apply.yml --ref main -f target=dev
```

The workflow provisions the environment and initializes application and SMTP secrets after a successful apply. Initial ECS services may not be healthy until application deployment completes.

For local provisioning, use `make dev` followed by `make secrets-dev` (or the corresponding PROD targets). Export `ALERT_EMAIL` first. Do not force secret regeneration on a live environment: existing encryption keys and SMTP credentials must be preserved.

### 3. First application deployment

```bash
gh workflow run app.yml --ref main -f target=dev -f first_deploy_dev=true
```

The workflow builds and scans the images, publishes immutable Git-SHA tags to ECR, and deploys the selected environment. First deployment temporarily suspends service autoscaling, stops services, runs full database migrations and `db:seed`, starts the services, restores autoscaling, closes public registrations and runs HTTPS smoke tests.

After DEV is healthy, provision PROD with `target=prod` in `infra-apply.yml`, then promote the tested image tag:

```bash
gh workflow run app.yml --ref main -f target=prod -f image_tag=<git-sha> -f first_deploy_prod=true
```

Replace `<git-sha>` with the actual tested tag present in both ECR repositories. Approve PROD jobs in GitHub Actions. Use `target=both` for the normal DEV-to-PROD sequence.

### 4. Create an administrator

Run once for each environment, replacing the email and environment as needed:

```bash
bash scripts/run-task.sh dev bin/tootctl accounts create admin --email you@example.com --confirmed --role Owner
bash scripts/run-task.sh dev bundle exec rails runner 'u = Account.find_local("admin").user; u.approve! unless u.approved?; puts u.reload.approved'
```

Keep the generated password private and change it after signing in. Administrator creation is intentionally manual; it is not part of CI/CD. Public registration is closed automatically during the first deployment.

## CI/CD workflows

| Workflow | Trigger | Purpose |
| --- | --- | --- |
| `infra-pr.yml` | Infrastructure PR | Formatting, validation, TFLint, Trivy configuration scan and Terraform plan summary |
| `infra-apply.yml` | Main push / manual | Infrastructure apply and secret initialization; DEV, PROD or both |
| `app.yml` | Application-related main push / manual | Hadolint, Buildx, Trivy image scan, ECR publication, migrations, deployment and smoke tests |
| `rollback.yml` | Manual | Restore ECS services to previous, recorded or SHA-selected task definitions |
| `ami-refresh.yml` | Weekly / manual | Check ECS-optimized AMI and refresh EC2 instances when required |

GitHub Actions authenticates to AWS through OIDC rather than stored AWS access keys. Application roles are scoped to their operations; infrastructure apply roles currently have broad administrator permissions. PROD deployments require approval. SES SMTP credentials are a separate long-lived credential stored in Secrets Manager.

Application images are built once and promoted using the same immutable Git-SHA tag. A deployment of an already-running image avoids unnecessary task definition revisions. Subsequent deployments use pre-deployment migrations, service updates, post-deployment migrations and smoke tests.

## Operations and rollback

Deploy an existing image through `app.yml` with `target` and `image_tag`; omit first-deployment flags for an initialized database.

Rollback can be triggered through GitHub Actions or locally:

```bash
bash scripts/rollback.sh dev previous
```

Supported revision selectors are `previous`, `recorded` and `sha:<git-sha>`. Verify that the selected task definitions contain known-good images before rolling back. Rollback does not reverse database migrations. See the [runbook](docs/runbook.md) and [migration ADR](docs/adr/0001-migration-deployment-sequence.md).

Each environment provides a CloudWatch dashboard (`<prefix>-overview`), service log groups, alarms for ECS, ALB, RDS, Redis and Sidekiq, and an SNS alert topic. The Sidekiq Lambda publishes queue size and latency metrics every minute. Confirm the SNS email subscription before relying on notifications.

**Important:** `LOCAL_DOMAIN` is part of Mastodon's permanent federated identity. Choose the final hostname before first deployment; changing it later can break federation. See [ADR-0004](docs/adr/0004-dns-tls-in-bootstrap.md).

## Verification results

| Test | DEV | PROD |
| --- | --- | --- |
| Infrastructure apply | Passed | Passed |
| Initial application deployment and HTTPS smoke tests | Passed | Passed |
| Repeat application deployment | Not separately recorded | Passed |
| Infrastructure PR checks and plan | Passed | Plan passed |
| Rollback workflow | Passed | Not repeated |
| AMI refresh workflow | Passed | Not repeated |
| ECS services and autoscaling configuration | Verified | Verified |
| CloudWatch, Sidekiq metrics and SNS email | Verified | Verified |
| Automatic secret initialization in infra workflow | Not separately tested | Passed |

PROD verification confirmed seven running ECS tasks, 32 dashboard widgets, 12 Sidekiq metrics and successful SNS email delivery. The DEV rollback test used task definition revisions of the same application version. Actual AMI replacement, roll-forward, load-driven autoscaling and database rollback were not separately tested. Dashboard widget existence and metric registration were verified, not every individual metric value. The PR plan was not applied as part of the PR test.

## Cost and cleanup

This deployment is not guaranteed to be free. ECS instances, NAT gateways, ALB, RDS, ElastiCache, public IPv4 addresses, CloudWatch and storage can generate charges even with little traffic. PROD uses three NAT gateways and more compute capacity than DEV. Actual costs depend on runtime, scaling, region and AWS account credits; use AWS Pricing Calculator and Billing for current estimates and actual charges.

Destroy DEV when testing is finished:

```bash
make destroy-dev
```

For PROD, first review deletion protection on RDS and ALB, versioned S3 bucket contents and final snapshot requirements. Back up any data that must be retained, then prepare the protected resources for deletion before running:

```bash
bash scripts/env-destroy.sh prod
```

The destroy script prepares ECS services and capacity providers for teardown before destroying the environment. Review remaining resources and charges afterward, including snapshots, logs and retained secrets. The updated teardown automation has not yet been verified against a live PROD environment. Bootstrap resources are managed separately and remain available for redeployment.

## Further documentation

- [Architecture diagram](docs/architecture.drawio)
- [Operations runbook](docs/runbook.md)
- [Architecture decision records](docs/adr/)

Use `make validate` for Terraform validation without AWS credentials; an internet connection is required to download modules and providers. Use `make fmt` for formatting and `make lock` to regenerate provider lock files. Commit lock files, not Terraform state, credentials or Terragrunt caches.

Optional extensions such as WAF, OpenSearch, Graviton compute and k6 load testing are outside the implemented scope.

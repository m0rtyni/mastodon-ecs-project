# ADR-0005: Secrets generated outside Terraform, SES SMTP credentials instead of IAM

Status: accepted

## Context

Mastodon needs `SECRET_KEY_BASE`, `OTP_SECRET`, three Active Record encryption keys and a VAPID key pair. They must be generated once and never change: rotating them invalidates sessions, two-factor enrolments, encrypted columns or push subscriptions. The task forbids secrets in code or images. Terraform state is encrypted but still readable by everyone who can read the state bucket and by the plan role.

Mastodon sends mail through plain SMTP only. It has no SES API client and therefore cannot use an ECS task role for mail, unlike S3, where the AWS SDK picks up the task role automatically.

## Decision

- Terraform creates the secret containers (`<project>/<env>/mastodon_env_vars`, `<project>/<env>/mastodon_smtp_env_vars`) with a placeholder value and `ignore_secret_changes = true`, so real values never enter the plan or state.
- `scripts/generate-secrets.sh <env>` generates the real values locally, writes them with `put-secret-value`, and refuses to overwrite existing ones without `--force`.
- ECS tasks receive them only through the container `secrets` block, so they are injected by the execution role at start and do not appear in task definitions, images or logs.
- The database password is owned by RDS (`manage_master_user_password`) and referenced as `<secret-arn>:password::`, which keeps it out of the repository and allows rotation.
- For SES the decision is SMTP credentials of a dedicated IAM user (`<prefix>-ses-smtp`). Its policy allows only `ses:SendRawEmail` on the one identity and configuration set, restricted to the environment's from-address domain. The access key is created by the script and the derived SMTP password is stored in Secrets Manager. IAM role based sending is not possible with Mastodon's SMTP client, so the long-lived key is the narrowest available option and is rotated by re-running the script with `--force`.
- Media access to S3 uses the task role, never access keys.

## Consequences

- A fresh environment needs one manual step (`make secrets-<env>`) between `apply` and the first deployment. Tasks fail to start with placeholder secrets until it runs.
- Losing the secret value means the generated data is gone. Secrets Manager's recovery window (7 days in dev, 30 in prod) is the safety net.

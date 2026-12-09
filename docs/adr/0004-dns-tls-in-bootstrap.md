# ADR-0004: Delegated Route 53 zone and wildcard certificate in bootstrap

Status: accepted

## Context

ACM validation records must stay in DNS forever for automatic renewal, and the certificate must not be recreated on every environment apply. The environments must be destroyable without losing the certificate or breaking the DNS delegation handed to the mentor. CloudFront requires its certificate in `us-east-1`, which is also the only region of this project.

## Decision

- `bootstrap/dns-zone` creates one public hosted zone for `root_domain`. The parent owner (the mentor) adds one NS delegation for it. This is the only manual DNS action.
- `bootstrap/acm` requests one certificate for `root_domain` and `*.root_domain`, validated through DNS records written into that zone. It is applied once and survives `destroy` of both environments.
- Each environment owns only its record set: web alias to the ALB, media alias to CloudFront, SES DKIM, MAIL FROM and DMARC records. All hostnames are a single label below the zone (`social`, `social-media`, `dev-social`, `dev-social-media`), so the wildcard covers every one of them.
- Both the ALB HTTPS listener and the CloudFront distribution use the same certificate. HTTP is redirected to HTTPS at the ALB, and CloudFront redirects viewers to HTTPS.

## Consequences

- Destroying an environment never touches certificates or validation records.
- A third party only needs to change `root_domain` in `project.hcl` and delegate the new zone.
- If a parent zone is not delegable, the DKIM records are available as an output of the `ses` unit and can be created by hand, but certificate validation then also needs manual CNAME records.
- `LOCAL_DOMAIN` is derived from `web_subdomain` and `root_domain`. It identifies every account on the server in ActivityPub (`@user@domain`) and is baked into remote servers' copies of actors and activities, so it must be chosen before the first user exists and can never change afterwards.

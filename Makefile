SHELL := /usr/bin/env bash

.PHONY: help preflight bootstrap dev prod destroy-dev secrets-dev secrets-prod validate lock fmt

help:
	@echo "make preflight      check tools, project.hcl placeholders and AWS credentials"
	@echo "make bootstrap      state bucket, DNS zone, ACM, ECR, OIDC roles, budget (run once)"
	@echo "make dev            apply the dev environment"
	@echo "make prod           apply the prod environment"
	@echo "make destroy-dev    destroy the dev environment"
	@echo "make secrets-dev    generate Mastodon and SMTP secrets for dev (once)"
	@echo "make secrets-prod   generate Mastodon and SMTP secrets for prod (once)"
	@echo "make validate       init without backend and validate every unit"
	@echo "make lock           regenerate provider lock files for all platforms"
	@echo "make fmt            format terraform and terragrunt files"

preflight:
	scripts/preflight.sh

bootstrap: preflight
	scripts/bootstrap.sh

dev: preflight
	scripts/env-apply.sh dev

prod: preflight
	scripts/env-apply.sh prod

destroy-dev:
	scripts/env-destroy.sh dev

secrets-dev:
	scripts/generate-secrets.sh dev

secrets-prod:
	scripts/generate-secrets.sh prod

validate:
	scripts/validate.sh

lock:
	scripts/lock.sh

fmt:
	terraform fmt -recursive terragrunt/_catalog
	terragrunt hcl fmt --working-dir terragrunt

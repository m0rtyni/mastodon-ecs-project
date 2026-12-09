#!/usr/bin/env bash
set -euo pipefail

. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

failures=0

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  failures=$((failures + 1))
}

ok() {
  printf 'ok:   %s\n' "$*"
}

version_ge() {
  [ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -n1)" = "$2" ]
}

for tool in terraform terragrunt aws jq dig python3 openssl curl git; do
  if command -v "${tool}" > /dev/null 2>&1; then
    ok "${tool} found"
  else
    fail "${tool} not found"
  fi
done

if command -v terraform > /dev/null 2>&1; then
  tf_version="$(terraform version -json | jq -r .terraform_version)"
  if version_ge "${tf_version}" "1.10.0"; then
    ok "terraform ${tf_version}"
  else
    fail "terraform ${tf_version} is older than 1.10.0"
  fi
fi

if command -v terragrunt > /dev/null 2>&1; then
  tg_version="$(terragrunt --version | head -n1 | sed 's/[^0-9.]*\([0-9][0-9.]*\).*/\1/')"
  if version_ge "${tg_version}" "0.93.0"; then
    ok "terragrunt ${tg_version}"
  else
    fail "terragrunt ${tg_version} is too old, use the version from .mise.toml"
  fi
fi

if command -v aws > /dev/null 2>&1; then
  aws_version="$(aws --version 2>&1 | sed 's|aws-cli/\([0-9.]*\).*|\1|')"
  if version_ge "${aws_version}" "2.0.0"; then
    ok "aws cli ${aws_version}"
  else
    fail "aws cli ${aws_version} is older than 2.0.0"
  fi
fi

if grep -nE 'change-me|"000000000000"' "${PROJECT_FILE}" > /dev/null 2>&1; then
  fail "terragrunt/project.hcl still contains placeholders (change-me or 000000000000):"
  grep -nE 'change-me|"000000000000"' "${PROJECT_FILE}" >&2
else
  ok "project.hcl has no placeholders"
fi

if [ ! -s "${REPO_ROOT}/app/MASTODON_VERSION" ]; then
  fail "app/MASTODON_VERSION is missing or empty"
else
  ok "mastodon version $(tr -d '[:space:]' < "${REPO_ROOT}/app/MASTODON_VERSION")"
fi

if [ "${AWS_REGION}" = "us-east-1" ]; then
  ok "region us-east-1"
else
  fail "aws_region in project.hcl must be us-east-1, got ${AWS_REGION}"
fi

if command -v aws > /dev/null 2>&1; then
  if caller_account="$(aws sts get-caller-identity --query Account --output text 2> /dev/null)"; then
    if [ "${caller_account}" = "${AWS_ACCOUNT_ID}" ]; then
      ok "aws credentials belong to account ${AWS_ACCOUNT_ID}"
    else
      fail "aws credentials belong to ${caller_account} but project.hcl says ${AWS_ACCOUNT_ID}"
    fi
  else
    fail "aws sts get-caller-identity failed, check your credentials"
  fi
  cli_region="$(aws configure get region 2> /dev/null || true)"
  if [ -n "${cli_region}" ] && [ "${cli_region}" != "us-east-1" ]; then
    fail "aws cli default region is ${cli_region}, expected us-east-1"
  fi
fi

if [ "${failures}" -gt 0 ]; then
  printf '\n%d check(s) failed\n' "${failures}" >&2
  exit 1
fi

printf '\nall checks passed\n'

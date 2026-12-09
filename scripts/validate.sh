#!/usr/bin/env bash
set -euo pipefail

root="$(git rev-parse --show-toplevel)"
target="${1:-terragrunt}"

cd "${root}/${target}"

terragrunt run --all --non-interactive --parallelism 4 -- init -backend=false -input=false
terragrunt run --all --non-interactive --no-auto-init -- validate

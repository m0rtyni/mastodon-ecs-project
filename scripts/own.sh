#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
target="${1:-$(cd "${SCRIPT_DIR}/.." && pwd)}"
strip_git=false
[ "${2:-}" = "--strip-git" ] && strip_git=true

[ -d "${target}" ] || {
  echo "error: ${target} is not a directory" >&2
  exit 1
}

owner="${SUDO_USER:-$(id -un)}"
group="$(id -gn "${owner}")"

run() {
  if [ -w "${target}" ] && [ -z "$(find "${target}" ! -user "${owner}" -print -quit 2> /dev/null)" ]; then
    "$@"
  else
    sudo "$@"
  fi
}

echo "target: ${target}"
echo "owner:  ${owner}:${group}"

find "${target}" \( -name .DS_Store -o -name '._*' -o -name Thumbs.db -o -name desktop.ini \) -type f -delete

find "${target}" \( -name .terragrunt-cache -o -name .terraform -o -name __pycache__ -o -name lambda-build \) -type d -prune -exec rm -rf {} +

if [ "${strip_git}" = true ]; then
  rm -rf "${target}/.git"
fi

if command -v xattr > /dev/null 2>&1; then
  run xattr -cr "${target}"
fi

if command -v chflags > /dev/null 2>&1; then
  run chflags -R nouchg,noschg "${target}" 2> /dev/null || true
fi

run chown -R "${owner}:${group}" "${target}"

find "${target}" -type d -exec chmod 755 {} +
find "${target}" -type f -exec chmod 644 {} +
find "${target}" -type f \( -name '*.sh' \) -exec chmod 755 {} +

find "${target}" -exec touch -h {} +

echo "done: owner set, caches and OS metadata removed, permissions normalised, timestamps reset"

#!/usr/bin/env bash
set -euo pipefail

. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

base_url="${1:-}"
expected_sha="${2:-}"
[ -n "${base_url}" ] || die "usage: smoke-test.sh <base-url> [expected-git-sha]"
base_url="${base_url%/}"
require_tools curl jq openssl

fetch() {
  curl -fsSL --retry 12 --retry-delay 10 --retry-all-errors --connect-timeout 10 --max-time 30 "$@"
}

log "GET ${base_url}/health"
[ "$(fetch "${base_url}/health" | tr -d '[:space:]')" = "OK" ] || die "/health did not return OK"

log "GET ${base_url}/"
fetch "${base_url}/" | grep -qi '<title>' || die "main page has no <title>"

log "GET ${base_url}/api/v1/instance"
fetch -H 'Accept: application/json' "${base_url}/api/v1/instance" \
  | jq -e '.version and (.uri // .domain)' > /dev/null || die "/api/v1/instance returned unexpected JSON"

log "GET ${base_url}/api/v1/streaming/health"
[ "$(fetch "${base_url}/api/v1/streaming/health" | tr -d '[:space:]')" = "OK" ] || die "streaming health did not return OK"

if [ -n "${expected_sha}" ]; then
  log "GET ${base_url}/version.txt"
  fetch "${base_url}/version.txt" | grep -q "git_sha=${expected_sha}" || die "version.txt does not contain git_sha=${expected_sha}"
fi

log "websocket handshake against ${base_url}/api/v1/streaming"
ws_code="$(curl -sS --http1.1 -o /dev/null -w '%{http_code}' --max-time 8 \
  -H 'Connection: Upgrade' -H 'Upgrade: websocket' -H 'Sec-WebSocket-Version: 13' \
  -H "Sec-WebSocket-Key: $(openssl rand -base64 16)" \
  "${base_url}/api/v1/streaming?stream=public" || true)"
case "${ws_code}" in
  101 | 200 | 401) log "streaming answered ${ws_code}" ;;
  *) die "websocket handshake returned ${ws_code}, expected 101, 200 or 401 from the streaming service" ;;
esac

log "smoke tests passed"

#!/usr/bin/env bash
set -euo pipefail

. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

env_name=""
force=false
for arg in "$@"; do
  case "${arg}" in
    --force) force=true ;;
    *) env_name="${arg}" ;;
  esac
done
require_env_name "${env_name}"
require_tools aws jq python3 openssl

app_secret="${PROJECT_SHORT}/${env_name}/mastodon_env_vars"
smtp_secret="${PROJECT_SHORT}/${env_name}/mastodon_smtp_env_vars"
smtp_user="$(env_prefix "${env_name}")-ses-smtp"

umask 077
workdir="$(mktemp -d)"
trap 'rm -rf "${workdir}"' EXIT

secret_exists() {
  aws secretsmanager describe-secret --secret-id "$1" > /dev/null 2>&1
}

secret_populated() {
  local value
  value="$(aws secretsmanager get-secret-value --secret-id "$1" --query SecretString --output text)" \
    || die "failed to read secret $1"

  printf '%s' "${value}" \
    | jq -e --arg k "$2" 'has($k) and (.[$k] | type == "string" and length > 0 and . != "pending-generate-secrets")' > /dev/null
}

secret_exists "${app_secret}" || die "secret ${app_secret} does not exist, apply the environment first"
secret_exists "${smtp_secret}" || die "secret ${smtp_secret} does not exist, apply the environment first"

if secret_populated "${app_secret}" SECRET_KEY_BASE && [ "${force}" != "true" ]; then
  log "${app_secret} is already populated, skipping (use --force to regenerate; this invalidates sessions, 2FA and push subscriptions)"
else
  log "generating application secrets"
  python3 -I - "${workdir}/app.json" <<'PY'
import base64
import json
import secrets
import string
import subprocess
import sys

alphabet = string.ascii_letters + string.digits


def alnum(length):
    return "".join(secrets.choice(alphabet) for _ in range(length))


def b64url(raw):
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode()


der = subprocess.run(
    ["openssl", "ecparam", "-name", "prime256v1", "-genkey", "-noout", "-outform", "DER"],
    check=True,
    capture_output=True,
).stdout
if der[:7] != bytes.fromhex("30770201010420") or der[-68:-65] != bytes.fromhex("034200") or der[-65] != 4:
    sys.exit("unexpected EC key DER layout from openssl")

document = {
    "SECRET_KEY_BASE": secrets.token_hex(64),
    "OTP_SECRET": secrets.token_hex(64),
    "ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY": alnum(32),
    "ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY": alnum(32),
    "ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT": alnum(32),
    "VAPID_PRIVATE_KEY": b64url(der[7:39]),
    "VAPID_PUBLIC_KEY": b64url(der[-65:]),
}
with open(sys.argv[1], "w") as handle:
    json.dump(document, handle)
PY
  aws secretsmanager put-secret-value --secret-id "${app_secret}" --secret-string "file://${workdir}/app.json" > /dev/null
  log "stored application secrets in ${app_secret}"
fi

if secret_populated "${smtp_secret}" SMTP_LOGIN && [ "${force}" != "true" ]; then
  log "${smtp_secret} is already populated, skipping (use --force to rotate)"
else
  aws iam get-user --user-name "${smtp_user}" > /dev/null 2>&1 || die "IAM user ${smtp_user} does not exist, apply the ses unit first"
  key_count="$(aws iam list-access-keys --user-name "${smtp_user}" --query 'length(AccessKeyMetadata)' --output text)"
  if [ "${key_count}" -ge 2 ]; then
    [ "${force}" = "true" ] || die "${smtp_user} already has two access keys, rerun with --force to delete the oldest"
    oldest="$(aws iam list-access-keys --user-name "${smtp_user}" --query 'sort_by(AccessKeyMetadata, &CreateDate)[0].AccessKeyId' --output text)"
    aws iam delete-access-key --user-name "${smtp_user}" --access-key-id "${oldest}"
    log "deleted the oldest access key of ${smtp_user}"
  fi
  aws iam create-access-key --user-name "${smtp_user}" --output json > "${workdir}/key.json"
  python3 -I - "${workdir}/key.json" "${AWS_REGION}" "${workdir}/smtp.json" <<'PY'
import base64
import hashlib
import hmac
import json
import sys


def sign(key, message):
    return hmac.new(key, message.encode("utf-8"), hashlib.sha256).digest()


def smtp_password(secret_key, region):
    signature = sign(("AWS4" + secret_key).encode("utf-8"), "11111111")
    for part in (region, "ses", "aws4_request", "SendRawEmail"):
        signature = sign(signature, part)
    return base64.b64encode(bytes([0x04]) + signature).decode()


with open(sys.argv[1]) as handle:
    key = json.load(handle)["AccessKey"]
document = {
    "SMTP_LOGIN": key["AccessKeyId"],
    "SMTP_PASSWORD": smtp_password(key["SecretAccessKey"], sys.argv[2]),
}
with open(sys.argv[3], "w") as handle:
    json.dump(document, handle)
PY
  aws secretsmanager put-secret-value --secret-id "${smtp_secret}" --secret-string "file://${workdir}/smtp.json" > /dev/null
  log "stored SMTP credentials in ${smtp_secret}"
fi

log "done; restart services (scripts/deploy.sh or aws ecs update-service --force-new-deployment) so tasks pick up new values"

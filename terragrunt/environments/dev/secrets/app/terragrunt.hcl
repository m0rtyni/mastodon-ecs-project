include "root" {
  path = find_in_parent_folders("root.hcl")
}

include "envcommon" {
  path   = "${dirname(find_in_parent_folders("root.hcl"))}/_catalog/envcommon/secret.hcl"
  expose = true
}

inputs = {
  name        = "${include.envcommon.locals.env.project_vars.project_short}/${include.envcommon.locals.env.environment.name}/mastodon_env_vars"
  description = "Mastodon application secrets, values written once by scripts/generate-secrets.sh"

  secret_string = jsonencode({
    SECRET_KEY_BASE                              = "pending-generate-secrets"
    OTP_SECRET                                   = "pending-generate-secrets"
    ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY         = "pending-generate-secrets"
    ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY   = "pending-generate-secrets"
    ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT = "pending-generate-secrets"
    VAPID_PRIVATE_KEY                            = "pending-generate-secrets"
    VAPID_PUBLIC_KEY                             = "pending-generate-secrets"
  })
}

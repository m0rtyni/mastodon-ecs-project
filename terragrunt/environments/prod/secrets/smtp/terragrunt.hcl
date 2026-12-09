include "root" {
  path = find_in_parent_folders("root.hcl")
}

include "envcommon" {
  path   = "${dirname(find_in_parent_folders("root.hcl"))}/_catalog/envcommon/secret.hcl"
  expose = true
}

inputs = {
  name        = "${include.envcommon.locals.env.project_vars.project_short}/${include.envcommon.locals.env.environment.name}/mastodon_smtp_env_vars"
  description = "SES SMTP credentials, values written by scripts/generate-secrets.sh"

  secret_string = jsonencode({
    SMTP_LOGIN    = "pending-generate-secrets"
    SMTP_PASSWORD = "pending-generate-secrets"
  })
}

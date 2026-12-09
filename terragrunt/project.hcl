locals {
  project       = "mastodon-ecs"
  project_short = "masto"
  owner         = "m0rtyni"

  aws_account_id = "014468369410"
  aws_region     = "us-east-1"
  region_short = lookup({
    "us-east-1"      = "use1"
    "us-east-2"      = "use2"
    "us-west-1"      = "usw1"
    "us-west-2"      = "usw2"
    "ca-central-1"   = "cac1"
    "sa-east-1"      = "sae1"
    "eu-west-1"      = "euw1"
    "eu-west-2"      = "euw2"
    "eu-west-3"      = "euw3"
    "eu-central-1"   = "euc1"
    "eu-north-1"     = "eun1"
    "eu-south-1"     = "eus1"
    "ap-south-1"     = "aps1"
    "ap-southeast-1" = "apse1"
    "ap-southeast-2" = "apse2"
    "ap-northeast-1" = "apne1"
    "ap-northeast-2" = "apne2"
  }, local.aws_region, replace(local.aws_region, "-", ""))

  github_repository      = "m0rtyni/mastodon-ecs-project"
  github_oidc_repository = "m0rtyni@113944190/mastodon-ecs-project@1467851095"

  root_domain = "mastodon-ecs.run.place"

  alert_emails       = [get_env("ALERT_EMAIL", "")]
  monthly_budget_usd = 50

  mastodon_version = trimspace(file("${get_repo_root()}/app/MASTODON_VERSION"))
}



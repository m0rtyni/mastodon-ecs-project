terraform {
  source = "tfr:///terraform-aws-modules/iam/aws//modules/iam-oidc-provider?version=6.12.0"
}

inputs = {
  url = "https://token.actions.githubusercontent.com"
}

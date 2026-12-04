# ---------------------------------------------------------------------------
# Run `sbin/bootstrap` to fill this file in interactively, or edit it by hand.
# Every value below is validated -- a bad value fails fast at `terraform plan`
# with an explanation, rather than as an opaque API error minutes later.
# ---------------------------------------------------------------------------

# Your GCP project ID, and its numeric project number.
# gcloud projects describe <project> --format='value(projectNumber)'
project     = "jeffreyhung-test"
project_num = "546928617664"

# Where regional resources (functions, workflows, schedulers) are created.
region = "us-west1"
zone   = "us-west1-b"

# Location for the buckets this template creates. Uppercase.
# Use a multi-region (US, EU) or a single region (US-WEST1).
bucket_location = "US"

# The GitHub repo allowed to authenticate via workload identity, "owner/repo".
# Tokens from any other repository are rejected at the provider level.
github_repository = "getsentry/secure-cloud-functions-template"

# GitHub's immutable numeric id for that repo, as a string. Optional but
# recommended: a repository NAME can be reused after a rename or deletion, the
# id cannot. `sbin/bootstrap` fills this in when the `gh` CLI is available, or:
#   gh api repos/<owner>/<repo> --jq .id
github_repository_id = null

# Owning team. Applied as the `owner` label on every resource.
# Must be a valid GCP label value: lowercase, no spaces.
owner = "team-security"

# Secret Manager secrets to create. Names only -- values are added out of band,
# see secrets/readme.md. Start empty and add as your functions need them.
secrets = [
  "test_key_1",
  "test_key_2",
  "GH_APP_ID",
  "GH_APP_INSTALLATION_ID",
  "GH_APP_PRI_KEY",
]

# Extra values you want to reference from a terraform.yaml as `$name`.
# `project`, `region`, `zone` and `owner` are always available already.
template_variables = {}

# The service account `terraform apply` runs as. THE DEFAULT IS TO SET THIS to
# an account that already has access to an existing, shared workload identity
# pool (README, "BYO workload identity") -- nothing new is created that way.
#
# null makes this template create its own pool, provider and service accounts.
# That is standing federated-auth infrastructure; only leave it null if you
# genuinely cannot use a shared pool. `sbin/bootstrap` asks, and makes you
# confirm before choosing null.
deploy_sa_email = null

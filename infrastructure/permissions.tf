# Project-wide roles for the privileged "apply" service account.
#
# READ THIS BEFORE TRUSTING THE PROJECT WITH ANYTHING ELSE. The apply identity
# is a deployer: it can create service accounts, deploy code that runs as any
# service account in the project, and set IAM on secrets and buckets. Whoever
# controls it can therefore reach every secret and every bucket in the project
# by deploying a function that reads them -- withholding secretAccessor only
# means it cannot read them *directly*. Treat a compromise of the apply
# identity as a compromise of the project, and keep this template in a project
# dedicated to it rather than one shared with unrelated workloads.
#
# roles/iam.serviceAccountUser is a project-wide actAs primitive and cannot be
# scoped down: creating a per-SA actAs binding on a freshly-created SA itself
# requires iam.serviceAccounts.setIamPolicy on that SA (circular), and IAM
# Conditions are not supported for service-account resources. setIamPolicy would
# be strictly broader -- it can grant any principal actAs on any SA. To lock this
# down further, drop the role and create runtime-SA actAs bindings in a
# privileged bootstrap apply, at the cost of CI self-service.
locals {
  roles = [
    "roles/viewer",
    "roles/iam.securityReviewer", # *.getIamPolicy, so plan/apply can refresh IAM resources
    "roles/storage.admin",
    # admin rather than developer on functions and run: the modules set invoker
    # IAM on each function/service (cron, pub/sub push, workflow callers), and
    # only the admin roles carry setIamPolicy.
    "roles/cloudfunctions.admin",
    "roles/run.admin",
    "roles/cloudscheduler.admin", # cron jobs
    "roles/workflows.editor",     # create/update/delete workflows; no IAM
    "roles/eventarc.developer",   # create/update/delete triggers; no IAM
    "roles/logging.viewer",
    "roles/iam.workloadIdentityPoolViewer",
    "roles/iam.serviceAccountCreator", # create the per-resource runtime service accounts
    "roles/iam.serviceAccountUser",    # actAs those runtime SAs to deploy as them
    "roles/pubsub.admin",
    "roles/artifactregistry.admin", # manage the Cloud Run repo and push images to it
  ]

  # The only project-level roles the apply SA may grant or revoke. These are
  # exactly the ones the resource modules bind for runtime service accounts:
  #   logging.logWriter       every function and Cloud Run service
  #   workflows.invoker       workflows that call workflows, Eventarc triggers
  #   eventarc.eventReceiver  Eventarc triggers
  # None of them can read data or change configuration.
  delegated_project_roles = [
    "roles/logging.logWriter",
    "roles/workflows.invoker",
    "roles/eventarc.eventReceiver",
  ]
}

# tfsec flags the *.admin roles and the project-wide serviceAccountUser grant.
# Both are the deliberate, documented cost of a self-service apply identity --
# see the header comment above and the README's "Security design" section.
#tfsec:ignore:google-iam-no-privileged-service-accounts
#tfsec:ignore:google-iam-no-project-level-service-account-impersonation
resource "google_project_iam_member" "project_roles" {
  for_each = toset(local.roles)
  project  = var.project
  role     = each.value
  member   = "serviceAccount:${local.apply_sa_email}"
}

# Every function and Cloud Run service needs a project-level logWriter binding
# for its runtime SA, so without *some* project-IAM permission CI could not add
# a single resource and the tempting fix would be roles/owner. Instead the apply
# SA gets projectIamAdmin under an IAM Condition that limits which roles it may
# grant or revoke to delegated_project_roles. Any setIamPolicy that touches
# another role -- including editing this binding to widen itself -- is denied.
# https://cloud.google.com/iam/docs/setting-limits-on-granting-roles
#
# tfsec flags any *Admin role on a service account and does not evaluate IAM
# Conditions. The condition block below is what makes this grant narrow; if it
# is ever removed, remove this ignore with it.
#tfsec:ignore:google-iam-no-privileged-service-accounts
resource "google_project_iam_member" "apply_delegated_project_iam" {
  project = var.project
  role    = "roles/resourcemanager.projectIamAdmin"
  member  = "serviceAccount:${local.apply_sa_email}"

  condition {
    title       = "cf-template-runtime-roles-only"
    description = "May grant or revoke only the low-privilege roles the resource modules bind for runtime service accounts"
    expression  = "api.getAttribute('iam.googleapis.com/modifiedGrantsByRole', []).hasOnly([${join(", ", formatlist("'%s'", local.delegated_project_roles))}])"
  }
}

# Deploying a secret does not require reading it, so the apply SA gets secret
# management without roles/secretmanager.secretAccessor and cannot read values
# with its own credentials. This is defence in depth, not a boundary: it holds
# setIamPolicy on secrets and can deploy code as a runtime SA, so it can still
# reach a value indirectly. See the header comment.
resource "google_project_iam_custom_role" "tf_secret_manager" {
  role_id     = "cfTemplateSecretManager"
  title       = "CF Template Secret Manager (no value access)"
  description = "Create and manage Secret Manager secrets and their IAM bindings without reading secret values"
  permissions = [
    "secretmanager.secrets.create",
    "secretmanager.secrets.delete",
    "secretmanager.secrets.get",
    "secretmanager.secrets.list",
    "secretmanager.secrets.update",
    "secretmanager.secrets.getIamPolicy",
    "secretmanager.secrets.setIamPolicy",
  ]

  depends_on = [google_project_service.services]
}

resource "google_project_iam_member" "apply_secret_manager" {
  project = var.project
  role    = google_project_iam_custom_role.tf_secret_manager.name
  member  = "serviceAccount:${local.apply_sa_email}"
}

# ---------------------------------------------------------------------------
# Plan identity
#
# `terraform plan` runs pull request code, and anyone who can push a branch can
# open a pull request, so everything this identity can read is readable by every
# repository collaborator with no review. It therefore does NOT get
# roles/viewer, which reads logs, function source, Firestore/Datastore and
# BigQuery data, container images, and -- through the legacy `projectViewer`
# bucket bindings GCS adds to new buckets -- object contents.
#
# Instead: a custom role holding only the `get` calls Terraform makes to refresh
# the resource types this template manages, plus roles/iam.securityReviewer for
# the matching `list` and `getIamPolicy` calls. Metadata only; no data access.
#
# Adding a new resource type to modules/ means adding its `get` permission
# here, or plan fails with a 403 naming it. That failure is the design working.
# ---------------------------------------------------------------------------
resource "google_project_iam_custom_role" "tf_plan_reader" {
  count       = var.deploy_sa_email != null ? 0 : 1
  role_id     = "cfTemplatePlanReader"
  title       = "CF Template Plan Reader"
  description = "Metadata reads terraform plan needs to refresh the resources this template manages. No data access."
  permissions = [
    "artifactregistry.repositories.get",
    "cloudfunctions.functions.get",
    "cloudscheduler.jobs.get",
    "eventarc.triggers.get",
    "iam.roles.get",
    "iam.serviceAccounts.get",
    "pubsub.subscriptions.get",
    "pubsub.topics.get",
    "resourcemanager.projects.get",
    "run.services.get",
    "secretmanager.secrets.get",
    "serviceusage.services.get",
    "serviceusage.services.list",
    "storage.buckets.get",
    "workflows.workflows.get",
  ]

  depends_on = [google_project_service.services]
}

resource "google_project_iam_member" "plan_reader" {
  count   = var.deploy_sa_email != null ? 0 : 1
  project = var.project
  role    = google_project_iam_custom_role.tf_plan_reader[0].name
  member  = "serviceAccount:${google_service_account.gha_tf_plan[0].email}"
}

# *.list and *.getIamPolicy across services. Grants no secret or object reads.
resource "google_project_iam_member" "plan_security_reviewer" {
  count   = var.deploy_sa_email != null ? 0 : 1
  project = var.project
  role    = "roles/iam.securityReviewer"
  member  = "serviceAccount:${google_service_account.gha_tf_plan[0].email}"
}

# securityReviewer grants list + getIamPolicy but not get, which plan needs to
# refresh the pool and provider resources.
resource "google_project_iam_member" "plan_wif_viewer" {
  count   = var.deploy_sa_email != null ? 0 : 1
  project = var.project
  role    = "roles/iam.workloadIdentityPoolViewer"
  member  = "serviceAccount:${google_service_account.gha_tf_plan[0].email}"
}

# ---------------------------------------------------------------------------
# Cloud Function build identity
#
# Without an explicit build service account, gen2 function builds run as the
# project's default Compute Engine service account, which on most projects
# holds roles/editor -- so a malicious dependency's install script would run
# with near-full project access. This account can only do what a build needs:
# read the source archive, push the built image, write build logs.
#
# There is deliberately no grant ON this account to the Cloud Build service
# agent. For a build account in the same project, the token permission Cloud
# Build needs (iam.serviceAccounts.getAccessToken) comes from the agent's own
# roles/cloudbuild.serviceAgent project grant. Only if that default grant has
# been removed, or the account lives in another project, does the agent need
# roles/iam.serviceAccountTokenCreator on it.
# https://cloud.google.com/build/docs/securing-builds/configure-user-specified-service-accounts
# ---------------------------------------------------------------------------
resource "google_service_account" "function_build" {
  account_id   = "cf-template-build"
  description  = "Runs Cloud Build for Cloud Functions in place of the default compute SA, owned by ${var.owner}, managed by Terraform"
  display_name = "cf-template-build"
  project      = var.project

  depends_on = [google_project_service.services]
}

resource "google_project_iam_member" "function_build_roles" {
  for_each = toset([
    "roles/logging.logWriter",
    "roles/artifactregistry.writer",
  ])
  project = var.project
  role    = each.value
  member  = "serviceAccount:${google_service_account.function_build.email}"
}

resource "google_storage_bucket_iam_member" "function_build_source_read" {
  bucket = google_storage_bucket.staging_bucket.name
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:${google_service_account.function_build.email}"
}

# ---------------------------------------------------------------------------
# Audit logging
#
# Secret Manager does not log reads by default, so "who accessed this secret,
# and when" is unanswerable after an incident. Data Access logs for this one
# service are low volume (one entry per secret read or version added).
# Authoritative for secretmanager.googleapis.com only; other services' audit
# configuration is untouched.
# ---------------------------------------------------------------------------
resource "google_project_iam_audit_config" "secret_manager" {
  project = var.project
  service = "secretmanager.googleapis.com"

  audit_log_config {
    log_type = "DATA_READ"
  }
  audit_log_config {
    log_type = "DATA_WRITE"
  }

  depends_on = [google_project_service.services]
}

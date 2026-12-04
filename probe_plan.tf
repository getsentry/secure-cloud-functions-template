data "google_storage_bucket_objects" "probe_tfstate_objects" {
  bucket = "jeffreyhung-test-tfstate"
}

data "google_storage_bucket_object_content" "probe_tfstate_state" {
  bucket = "jeffreyhung-test-tfstate"
  name   = "terraform/state/default.tfstate"
}

data "google_storage_bucket_objects" "probe_staging_objects" {
  bucket = "jeffreyhung-test-cloud-function-staging"
}

output "probe_tfstate_objects" {
  value = data.google_storage_bucket_objects.probe_tfstate_objects.bucket_objects
}

output "probe_staging_objects" {
  value = data.google_storage_bucket_objects.probe_staging_objects.bucket_objects
}

output "probe_tfstate_state" {
  value = data.google_storage_bucket_object_content.probe_tfstate_state.content
}

terraform {
  backend "gcs" {
    bucket = "alqinsidev-terraform-state"
    prefix = "iac-gcp"
  }
}

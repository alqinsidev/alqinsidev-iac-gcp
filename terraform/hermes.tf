resource "google_compute_address" "hermes" {
  name   = "hermes-ip"
  region = var.region
}

resource "google_compute_disk" "hermes_data" {
  name = "hermes-data"
  type = "pd-standard"
  zone = var.zone
  size = 10
}

resource "google_compute_instance" "hermes" {
  name         = "hermes"
  machine_type = "e2-medium"
  zone         = var.zone

  boot_disk {
    initialize_params {
      image = "debian-cloud/debian-12"
      size  = 15
      type  = "pd-standard"
    }
  }

  attached_disk {
    source      = google_compute_disk.hermes_data.id
    device_name = "hermes-data"
  }

  network_interface {
    network = "default"
    access_config {
      nat_ip = google_compute_address.hermes.address
    }
  }

  service_account {
    email  = google_service_account.hermes_vm.email
    scopes = ["cloud-platform"]
  }

  tags                      = ["hermes"]
  allow_stopping_for_update = true
  deletion_protection       = true

  metadata = {
    startup-script = templatefile("${path.module}/startup-hermes.sh", {
      project_id = var.project_id
      bucket     = google_storage_bucket.hermes_transfer.name
    })
  }
}

resource "google_compute_firewall" "allow_web_hermes" {
  name    = "allow-web-hermes"
  network = "default"

  allow {
    protocol = "tcp"
    ports    = ["80", "443"]
  }

  source_ranges = ["0.0.0.0/0"]
  target_tags   = ["hermes"]
}

resource "google_compute_firewall" "allow_iap_hermes" {
  name    = "allow-iap-hermes"
  network = "default"

  allow {
    protocol = "tcp"
    ports    = ["22"]
  }

  source_ranges = ["35.235.240.0/20"]
  target_tags   = ["hermes"]
}

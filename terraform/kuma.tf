resource "google_compute_address" "kuma" {
  name   = "kuma-ip"
  region = var.kuma_region
}

resource "google_compute_instance" "kuma" {
  name         = "kuma"
  machine_type = "e2-micro"
  zone         = var.kuma_zone

  boot_disk {
    initialize_params {
      image = "debian-cloud/debian-12"
      size  = 10
      type  = "pd-standard"
    }
  }

  network_interface {
    network = "default"
    access_config {
      nat_ip = google_compute_address.kuma.address
    }
  }

  service_account {
    email  = google_service_account.kuma_vm.email
    scopes = ["cloud-platform"]
  }

  tags                      = ["kuma"]
  allow_stopping_for_update = true
  deletion_protection       = true

  metadata = {
    startup-script = templatefile("${path.module}/startup-kuma.sh", {
      project_id   = var.project_id
      kuma_version = var.kuma_version
    })
  }
}

resource "google_compute_firewall" "allow_web_kuma" {
  name    = "allow-web-kuma"
  network = "default"

  allow {
    protocol = "tcp"
    ports    = ["80", "443"]
  }

  source_ranges = ["0.0.0.0/0"]
  target_tags   = ["kuma"]
}

resource "google_compute_firewall" "allow_iap_kuma" {
  name    = "allow-iap-kuma"
  network = "default"

  allow {
    protocol = "tcp"
    ports    = ["22"]
  }

  source_ranges = ["35.235.240.0/20"]
  target_tags   = ["kuma"]
}

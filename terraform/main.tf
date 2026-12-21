resource "google_compute_address" "k3s" {
  name   = "k3s-ip"
  region = var.region
}

resource "google_compute_instance" "k3s" {
  name         = "k3s"
  machine_type = "e2-medium"
  zone         = var.zone

  boot_disk {
    initialize_params {
      image = "debian-cloud/debian-12"
      size  = 30
      type  = "pd-standard"
    }
  }

  network_interface {
    network = "default"
    access_config {
      nat_ip = google_compute_address.k3s.address
    }
  }

  service_account {
    email  = google_service_account.k3s_vm.email
    scopes = ["cloud-platform"]
  }

  tags                      = ["k3s"]
  allow_stopping_for_update = true
  deletion_protection       = true

  # GCE runs startup-script at boot only; after changing the script, reset the VM:
  # gcloud compute instances reset k3s --zone asia-southeast2-a
  metadata = {
    startup-script = templatefile("${path.module}/startup-k3s.sh", {
      project_id  = var.project_id
      k3s_version = var.k3s_version
      k3s_config  = templatefile("${path.module}/k3s-config.yaml", { host = var.cluster_host })
    })
  }
}

resource "google_compute_firewall" "allow_web" {
  name    = "allow-web"
  network = "default"

  allow {
    protocol = "tcp"
    ports    = ["80", "443"]
  }

  source_ranges = ["0.0.0.0/0"]
  target_tags   = ["k3s"]
}

resource "google_compute_firewall" "allow_iap" {
  name    = "allow-iap"
  network = "default"

  allow {
    protocol = "tcp"
    ports    = ["22", "6443"]
  }

  source_ranges = ["35.235.240.0/20"]
  target_tags   = ["k3s"]
}

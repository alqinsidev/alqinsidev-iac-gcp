resource "cloudflare_dns_record" "cluster" {
  zone_id = var.cloudflare_zone_id
  name    = var.cluster_host
  type    = "A"
  content = google_compute_address.k3s.address
  ttl     = 1
  proxied = true
}

resource "cloudflare_dns_record" "ai_router" {
  zone_id = var.cloudflare_zone_id
  name    = "ai-router.alqinsidev.net"
  type    = "A"
  content = google_compute_address.k3s.address
  ttl     = 1
  proxied = true
}

resource "cloudflare_dns_record" "n8n" {
  zone_id = var.cloudflare_zone_id
  name    = "n8n.alqinsidev.net"
  type    = "A"
  content = google_compute_address.k3s.address
  ttl     = 1
  proxied = true
}

resource "cloudflare_dns_record" "hermes" {
  zone_id = var.cloudflare_zone_id
  name    = "hermes.alqinsidev.net"
  type    = "A"
  content = google_compute_address.hermes.address
  ttl     = 1
  proxied = true
}

resource "cloudflare_dns_record" "kuma" {
  zone_id = var.cloudflare_zone_id
  name    = "kuma.alqinsidev.net"
  type    = "A"
  content = google_compute_address.kuma.address
  ttl     = 1
  proxied = true
}

resource "cloudflare_dns_record" "shuri" {
  zone_id = var.cloudflare_harassa_zone_id
  name    = "shuri.harassa.my.id"
  type    = "A"
  content = google_compute_address.k3s.address
  ttl     = 1
  proxied = true
}

resource "cloudflare_dns_record" "login" {
  zone_id = var.cloudflare_zone_id
  name    = "login.alqinsidev.net"
  type    = "A"
  content = google_compute_address.k3s.address
  ttl     = 1
  proxied = true
}

resource "cloudflare_dns_record" "vault" {
  zone_id = var.cloudflare_zone_id
  name    = "vault.alqinsidev.net"
  type    = "A"
  content = google_compute_address.k3s.address
  ttl     = 1
  proxied = true
}

resource "cloudflare_origin_ca_certificate" "origin" {
  # Provider diffs hostnames as an ordered list; CF API returns sorted order.
  csr                = file("${path.module}/origin.csr")
  hostnames          = sort(["*.${var.cloudflare_zone_name}", var.cloudflare_zone_name, var.cluster_host, "*.harassa.my.id", "harassa.my.id"])
  request_type       = "origin-ecc"
  requested_validity = 5475
  zone_id            = var.cloudflare_zone_id
}

resource "cloudflare_dns_record" "land" {
  zone_id = var.cloudflare_zone_id
  name    = "land.alqinsidev.net"
  type    = "A"
  content = google_compute_address.k3s.address
  ttl     = 1
  proxied = true
}

resource "cloudflare_dns_record" "s3" {
  zone_id = var.cloudflare_zone_id
  name    = "s3.alqinsidev.net"
  type    = "A"
  content = google_compute_address.k3s.address
  ttl     = 1
  proxied = true
}

# created out-of-band via the Cloudflare API, adopted on the next apply
import {
  to = cloudflare_dns_record.studio
  id = "1069d40fc70998eab2de1294ae5d2a14/3fdabd3b5246754cdeba8d59cdb56b25"
}

resource "cloudflare_dns_record" "studio" {
  zone_id = var.cloudflare_zone_id
  name    = "studio.alqinsidev.net"
  type    = "A"
  content = google_compute_address.k3s.address
  ttl     = 1
  proxied = true
}

resource "cloudflare_dns_record" "se_api" {
  zone_id = var.cloudflare_zone_id
  name    = "se-api.alqinsidev.net"
  type    = "A"
  content = google_compute_address.k3s.address
  ttl     = 1
  proxied = true
}

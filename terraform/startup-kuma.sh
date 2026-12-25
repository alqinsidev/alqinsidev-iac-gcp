#!/usr/bin/env bash
set -euo pipefail
umask 077

PROJECT_ID="${project_id}"
KUMA_VERSION="${kuma_version}"

export DEBIAN_FRONTEND=noninteractive
if ! command -v docker >/dev/null 2>&1 || ! command -v nginx >/dev/null 2>&1 || ! command -v iptables >/dev/null 2>&1; then
  for i in $(seq 1 10); do
    apt-get update -qq && apt-get install -y -qq docker.io nginx iptables curl python3 && break
    sleep 10
  done
  apt-get clean
fi
systemctl enable --now docker
systemctl enable --now nginx

if [ ! -f /swapfile ]; then
  fallocate -l 1G /swapfile 2>/dev/null || dd if=/dev/zero of=/swapfile bs=1M count=1024 status=none
  chmod 600 /swapfile
  mkswap /swapfile >/dev/null
  swapon /swapfile
  grep -q '^/swapfile ' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi

/usr/sbin/iptables -t raw -C PREROUTING -s 172.17.0.0/16 -d 169.254.169.254 -p tcp --dport 80 -j DROP 2>/dev/null \
  || /usr/sbin/iptables -t raw -I PREROUTING -s 172.17.0.0/16 -d 169.254.169.254 -p tcp --dport 80 -j DROP

TOKEN=$(curl -sH 'Metadata-Flavor: Google' \
  'http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token' \
  | python3 -c 'import sys,json;print(json.load(sys.stdin)["access_token"])')

fetch_secret() {
  curl -sH "Authorization: Bearer $TOKEN" \
    "https://secretmanager.googleapis.com/v1/projects/$PROJECT_ID/secrets/$1/versions/latest:access" \
    | python3 -c 'import sys,json,base64;print(base64.b64decode(json.load(sys.stdin)["payload"]["data"]).decode(),end="")'
}

mkdir -p /etc/nginx/kuma
chmod 700 /etc/nginx/kuma
fetch_secret origin-ca-cert > /etc/nginx/kuma/tls.crt
fetch_secret origin-ca-key > /etc/nginx/kuma/tls.key
chmod 600 /etc/nginx/kuma/tls.key

cat > /etc/nginx/sites-available/kuma <<'NGINX'
map $http_upgrade $connection_upgrade {
    default upgrade;
    '' close;
}

server {
    listen 80;
    listen [::]:80;
    server_name kuma.alqinsidev.net;
    return 301 https://$host$request_uri;
}

server {
    listen 443 ssl http2;
    listen [::]:443 ssl http2;
    server_name kuma.alqinsidev.net;

    ssl_certificate /etc/nginx/kuma/tls.crt;
    ssl_certificate_key /etc/nginx/kuma/tls.key;

    client_max_body_size 10m;

    location / {
        proxy_pass http://127.0.0.1:3001;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection $connection_upgrade;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_buffering off;
        proxy_read_timeout 3600s;
    }
}
NGINX

ln -sf /etc/nginx/sites-available/kuma /etc/nginx/sites-enabled/kuma
rm -f /etc/nginx/sites-enabled/default
nginx -t
systemctl reload nginx 2>/dev/null || systemctl restart nginx

for i in $(seq 1 10); do
  docker pull "louislam/uptime-kuma:$KUMA_VERSION" && break
  sleep 10
done
docker rm -f uptime-kuma >/dev/null 2>&1 || true
docker run -d --name uptime-kuma --restart=always \
  -p 127.0.0.1:3001:3001 \
  -v /opt/uptime-kuma:/app/data \
  "louislam/uptime-kuma:$KUMA_VERSION"
docker image prune -f >/dev/null 2>&1 || true

# BEGIN origin-cert-refresh
cat > /opt/origin-cert-refresh.sh <<'SCRIPT'
#!/usr/bin/env bash
set -euo pipefail

CERT=/etc/nginx/kuma/tls.crt
KEY=/etc/nginx/kuma/tls.key

TOKEN=$(curl -fsS -H 'Metadata-Flavor: Google' \
  'http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token' \
  | python3 -c 'import sys,json;print(json.load(sys.stdin)["access_token"])')
PROJECT_ID=$(curl -fsS -H 'Metadata-Flavor: Google' \
  'http://metadata.google.internal/computeMetadata/v1/project/project-id')

fetch_secret() {
  curl -fsS -H "Authorization: Bearer $TOKEN" \
    "https://secretmanager.googleapis.com/v1/projects/$PROJECT_ID/secrets/$1/versions/latest:access" \
    | python3 -c 'import sys,json,base64;print(base64.b64decode(json.load(sys.stdin)["payload"]["data"]).decode(),end="")'
}

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fetch_secret origin-ca-cert > "$tmp/tls.crt"
fetch_secret origin-ca-key > "$tmp/tls.key"

if cmp -s "$tmp/tls.crt" "$CERT" && cmp -s "$tmp/tls.key" "$KEY"; then
  exit 0
fi

cp "$CERT" "$tmp/old.crt"
cp "$KEY" "$tmp/old.key"
install -m 600 -o root -g root "$tmp/tls.crt" "$CERT"
install -m 600 -o root -g root "$tmp/tls.key" "$KEY"
if ! nginx -t >/dev/null 2>&1; then
  install -m 600 -o root -g root "$tmp/old.crt" "$CERT"
  install -m 600 -o root -g root "$tmp/old.key" "$KEY"
  exit 1
fi
systemctl reload nginx
SCRIPT
chmod 700 /opt/origin-cert-refresh.sh

cat > /etc/systemd/system/origin-cert-refresh.service <<'UNIT'
[Unit]
Description=Refresh origin TLS certificate from Secret Manager
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/opt/origin-cert-refresh.sh
UNIT

cat > /etc/systemd/system/origin-cert-refresh.timer <<'UNIT'
[Unit]
Description=Periodic origin TLS certificate refresh

[Timer]
OnBootSec=45s
OnUnitActiveSec=300s
Persistent=true

[Install]
WantedBy=timers.target
UNIT

systemctl daemon-reload
systemctl enable --now origin-cert-refresh.timer
/opt/origin-cert-refresh.sh
# END origin-cert-refresh

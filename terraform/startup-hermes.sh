#!/usr/bin/env bash
set -euo pipefail
umask 077

PROJECT_ID="${project_id}"
BUCKET="${bucket}"
DATA_DIR=/srv/hermes/data
ENV_FILE=/etc/hermes/hermes.env

export DEBIAN_FRONTEND=noninteractive
if ! command -v docker >/dev/null 2>&1 || ! command -v nginx >/dev/null 2>&1 || ! command -v iptables >/dev/null 2>&1 || ! command -v python3 >/dev/null 2>&1; then
  for i in $(seq 1 10); do
    apt-get update -qq && apt-get install -y -qq docker.io nginx iptables curl python3 && break
    sleep 10
  done
  apt-get clean
fi
systemctl enable --now docker
systemctl enable --now nginx

# data disk: /dev/disk/by-id/google-hermes-data, formatted once, mounted at DATA_DIR
DEV=/dev/disk/by-id/google-hermes-data
mkdir -p "$DATA_DIR"
if [ -b "$DEV" ]; then
  if ! blkid "$DEV" >/dev/null 2>&1; then mkfs.ext4 -q "$DEV"; fi
  if ! mountpoint -q "$DATA_DIR"; then
    mount "$DEV" "$DATA_DIR"
    grep -qs " $DATA_DIR " /etc/fstab || echo "$DEV $DATA_DIR ext4 defaults,nofail 0 2" >> /etc/fstab
  fi
fi

# keep containers off the metadata server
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

mkdir -p /etc/nginx/hermes
chmod 700 /etc/nginx/hermes
fetch_secret origin-ca-cert > /etc/nginx/hermes/tls.crt
fetch_secret origin-ca-key > /etc/nginx/hermes/tls.key
chmod 600 /etc/nginx/hermes/tls.key

cat > /etc/nginx/sites-available/hermes <<'NGINX'
map $http_upgrade $connection_upgrade {
    default upgrade;
    '' close;
}

server {
    listen 80;
    listen [::]:80;
    server_name hermes.alqinsidev.net;
    return 301 https://$host$request_uri;
}

server {
    listen 443 ssl http2;
    listen [::]:443 ssl http2;
    server_name hermes.alqinsidev.net;

    ssl_certificate /etc/nginx/hermes/tls.crt;
    ssl_certificate_key /etc/nginx/hermes/tls.key;

    client_max_body_size 50m;

    location / {
        proxy_pass http://127.0.0.1:9120;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection $connection_upgrade;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_buffering off;
        proxy_request_buffering off;
        proxy_read_timeout 3600s;
        proxy_send_timeout 3600s;
    }
}
NGINX

ln -sf /etc/nginx/sites-available/hermes /etc/nginx/sites-enabled/hermes
rm -f /etc/nginx/sites-enabled/default
nginx -t
systemctl reload nginx 2>/dev/null || systemctl restart nginx

mkdir -p /etc/hermes

cat > /etc/systemd/system/hermes.service <<'UNIT'
[Unit]
Description=Hermes agent gateway
After=docker.service network-online.target
Wants=network-online.target
Requires=docker.service

[Service]
TimeoutStartSec=0
Restart=always
RestartSec=10
ExecStartPre=-/usr/bin/docker rm -f hermes
ExecStart=/usr/bin/docker run --rm --name hermes --pull missing \
  --env-file /etc/hermes/hermes.env \
  -e HERMES_HOME=/opt/data \
  -v /srv/hermes/data:/opt/data \
  -p 127.0.0.1:9120:9120 \
  --shm-size 1g \
  nousresearch/hermes-agent:v1.0.7 gateway run
ExecStop=/usr/bin/docker stop -t 60 hermes

[Install]
WantedBy=multi-user.target
UNIT

cat > /opt/hermes-sync.sh <<SYNC
#!/usr/bin/env bash
set -euo pipefail
BUCKET="${bucket}"
PREFIX=hermes
DATA_DIR=/srv/hermes/data
ENV_FILE=/etc/hermes/hermes.env
BASE="https://storage.googleapis.com/storage/v1/b/$BUCKET/o"

TOKEN=\$(curl -sH 'Metadata-Flavor: Google' \
  http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token \
  | python3 -c 'import sys,json;print(json.load(sys.stdin)["access_token"])')

code=\$(curl -s -o /dev/null -w "%%{http_code}" -H "Authorization: Bearer \$TOKEN" "\$BASE/\$PREFIX%2FREADY")
if [ "\$code" != "200" ]; then exit 0; fi

TMP=\$(mktemp -d)
trap 'rm -rf "\$TMP"' EXIT
curl -sf -H "Authorization: Bearer \$TOKEN" "\$BASE/\$PREFIX%2Fdata.tar.gz?alt=media" -o "\$TMP/data.tar.gz"
curl -sf -H "Authorization: Bearer \$TOKEN" "\$BASE/\$PREFIX%2Fhermes.env?alt=media" -o "\$TMP/hermes.env"

install -m 600 -o root -g root "\$TMP/hermes.env" "\$ENV_FILE"
systemctl stop hermes.service || true
find "\$DATA_DIR" -mindepth 1 -delete
tar xzf "\$TMP/data.tar.gz" -C "\$DATA_DIR"
chown -R 10000:10000 "\$DATA_DIR"
systemctl enable --now hermes.service
curl -sf -X DELETE -H "Authorization: Bearer \$TOKEN" "\$BASE/\$PREFIX%2FREADY" >/dev/null
SYNC
chmod 700 /opt/hermes-sync.sh

cat > /etc/systemd/system/hermes-sync.service <<'UNIT'
[Unit]
Description=Pull a hermes migration bundle from GCS when ready
After=network-online.target docker.service
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/opt/hermes-sync.sh
UNIT

cat > /etc/systemd/system/hermes-sync.timer <<'UNIT'
[Unit]
Description=Hermes migration sync check

[Timer]
OnBootSec=30s
OnUnitActiveSec=60s
Persistent=true

[Install]
WantedBy=timers.target
UNIT

systemctl daemon-reload
systemctl enable --now hermes-sync.timer

if [ -f "$DATA_DIR/config.yaml" ] && [ -f "$ENV_FILE" ]; then
  systemctl enable --now hermes.service
fi

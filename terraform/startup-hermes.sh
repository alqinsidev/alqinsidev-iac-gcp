#!/usr/bin/env bash
set -euo pipefail
umask 077

PROJECT_ID="${project_id}"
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
ExecStartPre=-/opt/hermes-vault-secrets.sh
ExecStartPre=-/usr/bin/docker rm -f hermes
ExecStart=/usr/bin/docker run --rm --name hermes --pull missing \
  --env-file /etc/hermes/hermes.env \
  -e HERMES_HOME=/opt/data \
  -v /srv/hermes/data:/opt/data \
  -p 127.0.0.1:9120:9120 \
  --shm-size 1g \
  nousresearch/hermes-agent:v1.1.1 gateway run
ExecStop=/usr/bin/docker stop -t 60 hermes

[Install]
WantedBy=multi-user.target
UNIT

# Vault is the single source of truth for the hermes env (kv/hermes): every key
# in that secret is rendered into /etc/hermes/hermes.env. A read-only periodic
# token lives in /etc/hermes/vault.env (provisioned once out of band). This
# script renews it, pulls kv/hermes, writes hermes.env and restarts the gateway
# only when the rendered env actually changed.
cat > /opt/hermes-vault-secrets.sh <<'SCRIPT'
#!/usr/bin/env bash
set -euo pipefail

ENV_FILE=/etc/hermes/hermes.env
VAULT_ENV=/etc/hermes/vault.env
LOG_FILE=/srv/hermes/data/hermes-vault.log
SECRET_PATH=hermes

log() { printf '%s %s\n' "$(date -u +%FT%TZ)" "$*" >> "$LOG_FILE" 2>/dev/null || true; }

if [ ! -r "$VAULT_ENV" ]; then log "missing $VAULT_ENV"; exit 1; fi
# shellcheck disable=SC1090
. "$VAULT_ENV"

curl -s -m 20 -o /dev/null -X POST -H "X-Vault-Token: $VAULT_TOKEN" \
  "$VAULT_ADDR/v1/auth/token/renew-self" || true

secret=$(curl -fsS -m 20 -H "X-Vault-Token: $VAULT_TOKEN" \
  "$VAULT_ADDR/v1/kv/data/$SECRET_PATH") || { log "fetch kv/$SECRET_PATH failed"; exit 1; }

key=$(python3 -c '
import json, re, sys
d = json.load(sys.stdin)["data"]["data"]
ok = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")
out = []
for k, v in sorted(d.items()):
    if not ok.match(k) or not isinstance(v, str) or "\n" in v:
        sys.stderr.write("invalid env entry: %r\n" % (k,))
        sys.exit(1)
    out.append(k + "=" + v)
print("\n".join(out))
' <<< "$secret") || { log "invalid entries in kv/$SECRET_PATH"; exit 1; }
if [ -z "$key" ]; then log "kv/$SECRET_PATH is empty"; exit 1; fi

tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
( umask 077; printf '%s\n' "$key" > "$tmp" )

# GH_TOKEN is stripped from Hermes child processes (Tier-1 secret), so git gets
# it from a token file via the credential helper instead of the environment.
GH_FILE=/srv/hermes/data/profiles/zeref/home/.github_token
gh_tok=$(sed -n 's/^GH_TOKEN=//p' "$tmp" | head -1)
if [ -n "$gh_tok" ]; then
  gh_tmp=$(mktemp)
  ( umask 077; printf '%s' "$gh_tok" > "$gh_tmp" )
  if ! cmp -s "$gh_tmp" "$GH_FILE" 2>/dev/null; then
    install -m 600 -o 10000 -g 10000 "$gh_tmp" "$GH_FILE"
    log "github token updated"
  fi
  rm -f "$gh_tmp"
fi

if cmp -s "$tmp" "$ENV_FILE"; then
  log "unchanged"
  exit 0
fi

install -m 600 -o root -g root "$tmp" "$ENV_FILE"
log "env updated from kv/$SECRET_PATH"
if systemctl is-active --quiet hermes.service; then
  systemctl restart hermes.service
  log "hermes.service restarted"
fi
SCRIPT
chmod 700 /opt/hermes-vault-secrets.sh

cat > /etc/systemd/system/hermes-vault.service <<'UNIT'
[Unit]
Description=Refresh hermes secrets from Vault
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/opt/hermes-vault-secrets.sh
UNIT

cat > /etc/systemd/system/hermes-vault.timer <<'UNIT'
[Unit]
Description=Periodic hermes secret refresh from Vault

[Timer]
OnBootSec=45s
OnUnitActiveSec=300s
Persistent=true

[Install]
WantedBy=timers.target
UNIT

systemctl daemon-reload
# the one-shot migration puller is gone: the transfer bucket was removed
systemctl disable --now hermes-sync.timer 2>/dev/null || true
rm -f /opt/hermes-sync.sh /etc/systemd/system/hermes-sync.service /etc/systemd/system/hermes-sync.timer
systemctl enable --now hermes-vault.timer

if [ -f "$DATA_DIR/config.yaml" ] && [ -f "$ENV_FILE" ]; then
  systemctl enable --now hermes.service
fi

# BEGIN origin-cert-refresh
cat > /opt/origin-cert-refresh.sh <<'SCRIPT'
#!/usr/bin/env bash
set -euo pipefail

CERT=/etc/nginx/hermes/tls.crt
KEY=/etc/nginx/hermes/tls.key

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

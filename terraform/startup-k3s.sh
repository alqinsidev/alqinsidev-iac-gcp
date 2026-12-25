#!/usr/bin/env bash
set -euo pipefail
umask 077
PROJECT_ID="${project_id}"
K3S_VERSION="${k3s_version}"
mkdir -p /etc/rancher/k3s
# Pods cannot reach GCE metadata DNS, so CoreDNS needs public resolvers.
cat > /etc/rancher/k3s/resolv.conf <<'EOF'
nameserver 1.1.1.1
nameserver 8.8.8.8
EOF
cat > /etc/rancher/k3s/config.yaml <<'EOF'
${k3s_config}
EOF
# Block pods (default k3s pod CIDR 10.42.0.0/16) from reaching GCE metadata
# before k3s or any pod starts.
if [ ! -x /usr/sbin/iptables ]; then
  apt-get update -qq && apt-get install -y -qq iptables
fi
/usr/sbin/iptables -t raw -C PREROUTING -s 10.42.0.0/16 -d 169.254.169.254 -j DROP 2>/dev/null \
  || /usr/sbin/iptables -t raw -I PREROUTING -s 10.42.0.0/16 -d 169.254.169.254 -j DROP

if ! command -v k3s >/dev/null 2>&1; then
  curl -sfL https://get.k3s.io | INSTALL_K3S_VERSION="$${K3S_VERSION}" sh -
fi
systemctl enable --now k3s

for i in $(seq 1 60); do
  k3s kubectl get nodes >/dev/null 2>&1 && break
  sleep 5
done

TOKEN=$(curl -sH 'Metadata-Flavor: Google' \
  'http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token' \
  | python3 -c 'import sys,json;print(json.load(sys.stdin)["access_token"])')

fetch_secret() {
  curl -sH "Authorization: Bearer $TOKEN" \
    "https://secretmanager.googleapis.com/v1/projects/$PROJECT_ID/secrets/$1/versions/latest:access" \
    | python3 -c 'import sys,json,base64;print(base64.b64decode(json.load(sys.stdin)["payload"]["data"]).decode(),end="")'
}

TMPDIR=$(mktemp -d)
trap 'rm -rf "$TMPDIR"' EXIT
fetch_secret origin-ca-cert > "$TMPDIR/tls.crt"
fetch_secret origin-ca-key > "$TMPDIR/tls.key"
k3s kubectl -n kube-system create secret tls origin-tls --cert="$TMPDIR/tls.crt" --key="$TMPDIR/tls.key" \
  --dry-run=client -o yaml | k3s kubectl apply -f -

# BEGIN origin-cert-refresh
cat > /opt/origin-cert-refresh.sh <<'SCRIPT'
#!/usr/bin/env bash
set -euo pipefail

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

if k3s kubectl -n kube-system get secret origin-tls -o jsonpath='{.data.tls\.crt}' 2>/dev/null \
  | base64 -d > "$tmp/current.crt" 2>/dev/null && cmp -s "$tmp/tls.crt" "$tmp/current.crt"; then
  exit 0
fi

k3s kubectl -n kube-system create secret tls origin-tls --cert="$tmp/tls.crt" --key="$tmp/tls.key" \
  --dry-run=client -o yaml | k3s kubectl apply -f - >/dev/null
SCRIPT
chmod 700 /opt/origin-cert-refresh.sh

cat > /etc/systemd/system/origin-cert-refresh.service <<'UNIT'
[Unit]
Description=Refresh origin TLS certificate from Secret Manager
After=network-online.target k3s.service
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/opt/origin-cert-refresh.sh
UNIT

cat > /etc/systemd/system/origin-cert-refresh.timer <<'UNIT'
[Unit]
Description=Periodic origin TLS certificate refresh

[Timer]
OnBootSec=60s
OnUnitActiveSec=300s
Persistent=true

[Install]
WantedBy=timers.target
UNIT

systemctl daemon-reload
systemctl enable --now origin-cert-refresh.timer
/opt/origin-cert-refresh.sh
# END origin-cert-refresh

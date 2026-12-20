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
# before k3s or any pod starts, and before this script touches metadata.
if [ ! -x /usr/sbin/iptables ]; then
  apt-get update -qq && apt-get install -y -qq iptables
fi
/usr/sbin/iptables -t raw -C PREROUTING -s 10.42.0.0/16 -d 169.254.169.254 -j DROP 2>/dev/null \
  || /usr/sbin/iptables -t raw -I PREROUTING -s 10.42.0.0/16 -d 169.254.169.254 -j DROP

get_token() {
  curl -fsS --max-time 10 --retry 3 --retry-delay 1 \
    -H 'Metadata-Flavor: Google' \
    'http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token' \
    | python3 -c 'import sys,json;print(json.load(sys.stdin)["access_token"])'
}

fetch_secret() {
  curl -fsS --max-time 30 --retry 2 --retry-delay 1 \
    -H "Authorization: Bearer $TOKEN" \
    "https://secretmanager.googleapis.com/v1/projects/$PROJECT_ID/secrets/$1/versions/latest:access" \
    | python3 -c 'import sys,json,base64;print(base64.b64decode(json.load(sys.stdin)["payload"]["data"]).decode(),end="")'
}

# kubelet reads the Localhost seccomp profile from its seccomp root before any
# pod starts, so it must exist on disk before k3s launches. Failures keep any
# previously written profile and never block the boot script.
TOKEN=$(get_token || true)
mkdir -p /var/lib/kubelet/seccomp
if [ -n "$TOKEN" ] \
  && fetch_secret openbot-seccomp > /var/lib/kubelet/seccomp/openbot.json.tmp 2>/dev/null \
  && python3 -c 'import json,sys;json.load(open(sys.argv[1]))' /var/lib/kubelet/seccomp/openbot.json.tmp 2>/dev/null; then
  chmod 0600 /var/lib/kubelet/seccomp/openbot.json.tmp
  mv /var/lib/kubelet/seccomp/openbot.json.tmp /var/lib/kubelet/seccomp/openbot.json
else
  rm -f /var/lib/kubelet/seccomp/openbot.json.tmp
fi

if ! command -v k3s >/dev/null 2>&1; then
  curl -sfL https://get.k3s.io | INSTALL_K3S_VERSION="$${K3S_VERSION}" sh -
fi
systemctl enable --now k3s

for i in $(seq 1 60); do
  k3s kubectl get nodes >/dev/null 2>&1 && break
  sleep 5
done

if [ -z "$TOKEN" ]; then
  TOKEN=$(get_token)
fi
TMPDIR=$(mktemp -d)
trap 'rm -rf "$TMPDIR"' EXIT
fetch_secret origin-ca-cert > "$TMPDIR/tls.crt"
fetch_secret origin-ca-key > "$TMPDIR/tls.key"
k3s kubectl -n kube-system create secret tls origin-tls --cert="$TMPDIR/tls.crt" --key="$TMPDIR/tls.key" \
  --dry-run=client -o yaml | k3s kubectl apply -f -

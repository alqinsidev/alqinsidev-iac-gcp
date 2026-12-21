#!/usr/bin/env python3
"""Rewrite the hermes data config for the standalone VM.

Run inside a pod that has the hermes PVC mounted at /opt/data:

    API_BASE=https://ai-router.alqinsidev.net/v1 python3 - < rewrite-config.py

Changes (idempotent):
  - base_url: in-cluster 9router service DNS -> the public router host
  - dashboard.trusted_proxies: in-cluster pod CIDR -> the VM nginx loopback
"""
import os
import re
import sys

API_BASE = os.environ["API_BASE"].rstrip("/")
OLD_BASE = "http://9router.9router.svc.cluster.local/v1"
TARGETS = ["/opt/data/config.yaml", "/opt/data/profiles/zeref/config.yaml"]
PROXIES = 'trusted_proxies:\n    - "127.0.0.1/32"\n    - "::1/128"\n'

rc = 0
for path in TARGETS:
    if not os.path.exists(path):
        print("missing:", path)
        rc = 1
        continue
    st = os.stat(path)
    src = open(path).read()
    dst = src.replace(OLD_BASE, API_BASE)
    dst = re.sub(r"trusted_proxies:\n(?:\s+- [^\n]*\n)+", PROXIES, dst)
    if OLD_BASE in dst or "10.42.0.0/16" in dst:
        print("still contains old values:", path)
        rc = 1
        continue
    if dst != src:
        with open(path, "w") as fh:
            fh.write(dst)
        os.chown(path, st.st_uid, st.st_gid)
        os.chmod(path, st.st_mode & 0o7777)
        print("rewritten:", path)
    else:
        print("unchanged:", path)
    print("  base_url lines:", [l.strip() for l in dst.splitlines() if "base_url" in l])
    print("  trusted_proxies lines:", [l.strip() for l in dst.splitlines() if "127.0.0.1" in l or "::1" in l])

sys.exit(rc)

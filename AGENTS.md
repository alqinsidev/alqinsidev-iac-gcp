# Agent Instructions for alqinsidev-iac-gcp

## GCP Project Constraints

- Billing: $300 GCP credit. Keep spend near zero.
- Allowed: anything we deploy, as long as total spend stays under $300.
- Before proposing a new GCP resource, state what it costs or that it is free-tier.

## Repo Facts

- `terraform/` is OpenTofu for GCP plus Cloudflare. `k8s/` is kustomize for apps on a k3s cluster.
- CI runs on GitHub Actions with keyless auth (GitHub OIDC to GCP WIF). `infra.yml` and `deploy.yml` both wait on the `production` approval gate for the apply job.
- A push to `main` is what deploys. PRs only validate.
- IAM, WIF, Secret Manager and API enable resources are bootstrap-only: the CI service account cannot create them. Apply them locally, then merge the PR.
- Vault (`vault.alqinsidev.net`, `kv/<app>`) is the source of truth for app secrets.

## Core Rules

### 1. No auto commit or open PR
Never commit, push, or open a pull request without explicit user approval. Wait for confirmation every time.

### 2. PR Description Format
```
## {What changed}

{One sentence what + why.}

### Before merging

**{Who}** must {action}:
1. {Step}
2. {Step}

### Files

| File | Change |
|---|---|
| `path/to/file` | {What changed} |
```

### 3. Plain prose
Code comments, docs, commit messages, PR descriptions: plain words, short sentences, no filler.

## Evidence over assumptions

Never present an assumption as fact. Every claim about system state, config, pricing, quotas, API behavior, or file content must cite its evidence: command output, file path and line, tool result, or doc URL.

- Unverified → label `unverified:` and state how to verify.
- Tool missing or access absent → say so and stop. Do not guess a plausible value.
- No invented defaults. No "probably" or "typically" stated as current state.
- Ask when the answer depends on an unknown.

## Lazy Senior Developer Principles
- Best code is code never written (YAGNI)
- Stdlib and native first
- Shortest diff, shortest explanation
- Deletion over addition
- Boring over clever
- Fewest files possible
- Non-trivial logic leaves ONE runnable check behind

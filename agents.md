# Agent Instructions for alqinsidev-iac-gcp

## Project Overview
Terraform IaC for GCP managing:
- **VM**: e2-micro `npm-server` running Nginx Proxy Manager + 9router AI Router + PostgreSQL (Docker)
- **Network**: Default VPC, subnetwork, firewall rules (TCP 80, 443, 20128; 81 from admin CIDR)
- **Registry**: Artifact Registry (Docker) for NPM images
- **DNS**: Cloudflare records for `npm.alqinsidev.net` and `ai-router.alqinsidev.net`
- **CI/CD**: GitHub Actions with OIDC (no service account keys)

**Zero drift guarantee**: All running resources defined in Terraform. `terraform plan` verifies zero drift.

## Core Rules

### 0. Superpowers Plugin Primary Directive
The superpowers plugin's process framework takes precedence. Invoke relevant skills BEFORE any response or action.

### 1. Git Operations → glab CLI
All GitLab operations: use `glab` CLI via bash. Never use webfetch for GitLab.

### 2. Code Verification → context7 MCP
Before claiming code is correct:
- Resolve library ID via context7 MCP
- Query docs for current API, config, or behavior
- Cross-check existing code against current docs

### 3. NO Auto Commit or Open MR/PR
Never commit, push, or open merge request without explicit user approval. Wait for confirmation every time.

### 4. MR Description Format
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

### 5. Anti-Slop for All Prose Output
Apply antislop skills to all prose: code comments, README files, documentation, commit messages, MR descriptions, any explanatory text.

| Task | Skill |
|---|---|
| Prose, headlines, tone, fake stats | `antislop-copywriting` |
| Code comments | `antislop-code` |
| UI, color, layout, motion | `antislop-ui` |
| Responsive, breakpoints, tap targets | `antislop-layoutmobile` |
| Contrast, keyboard, focus, a11y | `antislop-human` |
| Reference clone / measured design spec | `antislop-pixel` |
| Core rules R-01 to R-40 | `antislop` |

### 6. Skill Precedence
**UI / visual:**
1. `modern-web-guidance` — platform/API correctness (factual). Wins over design skills.
2. `antislop-human` — a11y veto (contrast, keyboard, focus). Non-negotiable.
3. `antislop-ui` — design, color, layout, motion.
4. `antislop-layoutmobile` — responsive, breakpoints, tap targets.

**Language:**
- Indonesian text → `bahasa-*` only. `antislop-copywriting` never fires for Indonesian.
- `bahasa-inti` = floor, always applies.
- Sub-domain most specific to task wins (blog→seo, landing→website, caption→marketing, paper→peneliti). Ambiguous → ask.
- English prose → `antislop-copywriting`.

**Video:**
- `reverse-any-video` = rebuild an exact existing video.
- `style-sampling` = new content in an existing style.
- Ambiguous → ask.

## Project-Specific Rules

### Terraform
- **Backend**: GCS bucket `alqinsidev-terraform-state` with prefix `iac-gcp`
- **Providers**: `google` (~> 5.0), `cloudflare` (~> 4.0), `null` (~> 3.0)
- **Required version**: >= 1.5.0
- **State locking**: Enabled via GCS backend
- **Drift detection**: Run `terraform plan` before any changes

### GCP Resources
| Resource | Terraform | Notes |
|---|---|---|
| Artifact Registry | `google_artifact_registry_repository` | `lifecycle.prevent_destroy = true` |
| VPC/Subnet | `data` sources (default network) | Already exist |
| Firewall (80/443) | `google_compute_firewall.allow_http_https_npm` | Target tags: http-server, https-server |
| Firewall (81) | `google_compute_firewall.allow_npm_admin` | Source: `var.admin_cidr` only |
| Firewall (20128) | `google_compute_firewall.allow_9router` | Pre-exists, import if needed |
| VM | `google_compute_instance.npm_server` | e2-micro, Debian 12, 10GB pd-standard |
| DNS | `cloudflare_record` (npm + ai-router) | Proxied, TTL=1 |

### VM Startup Script (Critical)
The startup script in `metadata.start-script` codifies ALL manual steps:
1. Install Docker + docker-compose
2. Deploy NPM + PostgreSQL + 9router via docker-compose
3. Create NPM proxy host config for `ai-router.alqinsidev.net`
4. Forward to `172.17.0.1:20128` (Docker host gateway)
5. Reload NPM nginx

**Key implementation detail**: NPM runs in Docker network, so proxy host must forward to `172.17.0.1` (Docker gateway), NOT `127.0.0.1`.

### Variables (terraform/variables.tf)
- `project_id` (required): GCP Project ID
- `region` (default: us-central1)
- `environment` (default: prod)
- `repository` (default: npm-proxy-manager)
- `cloudflare_api_token` (sensitive, required)
- `cloudflare_zone_id` (required)
- `cloudflare_zone_name` (default: alqinsidev.net)
- `admin_cidr` (default: current admin IP /32): source range for NPM UI port 81

### GitHub Actions Workflows
**`.github/workflows/terraform-plan.yml`:**
- Push to `main` → plan only
- Pull Request → plan only
- Manual → "Run workflow" button
- Jobs: `terraform-init` → `terraform-plan` (uploads artifact, 7-day retention)

**`.github/workflows/terraform-apply.yml`:**
- Manual only → "Run workflow" button
- Jobs: `terraform-init` → `terraform-apply` (fresh plan then apply same run)

**Auth**: OIDC via `GCP_WIF_PROVIDER` + `GCP_SERVICE_ACCOUNT` secrets

### Cost Monitoring (Free Tier)
| Resource | Limit | Cost |
|---|---|---|
| e2-micro VM | 720 hrs/month | $0 |
| 10GB Standard Disk | 8.2GB max | $0 |
| GCR Storage | 5GB free | $0 |
| Cloudflare DNS | Free | $0 |
| Terraform State GCS | 1GB free | $0 |

## Lazy Senior Developer Principles
- Best code is code never written (YAGNI)
- Stdlib and native first
- Shortest diff, shortest explanation
- Deletion over addition
- Boring over clever
- Fewest files possible
- Non-trivial logic leaves ONE runnable check behind

## Skill Invocation Protocol
1. Check available skills for task match
2. Invoke skill BEFORE any action (including clarifying questions)
3. Follow skill exactly
4. If multiple skills apply: process skills first, then implementation skills

## Red Flags - STOP and Check Skills
- "This is just a simple question"
- "I need more context first"
- "Let me explore the codebase first"
- "I can check git/files quickly"
- "Let me gather information first"
- "This doesn't need a formal skill"
- "I remember this skill"
- "This doesn't count as a task"
- "The skill is overkill"
- "I'll just do this one thing first"

## Common Tasks & Required Skills

| Task | Skills to Invoke |
|---|---|
| Modify Terraform resources | `modern-web-guidance` (for GCP provider docs), `systematic-debugging` if issues |
| Fix startup script | `systematic-debugging`, verify via `terraform plan` |
| Update GitHub Actions | `modern-web-guidance` (for actions syntax), context7 for `hashicorp/setup-terraform` |
| Debug 502/redirect loop | `systematic-debugging` - check NPM proxy host config, Cloudflare SSL mode |
| Add new DNS record | `cloudflare` provider docs via context7 |
| Cost optimization | `writing-plans` for analysis |

## Verification Before Completion
Always run:
```bash
cd terraform && terraform fmt && terraform validate && terraform plan
```
Before claiming any Terraform change is correct.
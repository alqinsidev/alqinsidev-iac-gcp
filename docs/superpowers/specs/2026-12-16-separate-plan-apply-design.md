# Separate Plan and Apply Workflows — Design

**Date:** 2026-12-16

## Intent

Deploy only when a human explicitly triggers it. Today a push to `main` plans and applies automatically.

## Goals

- Push to `main` and PRs run plan only, no deploy.
- Apply runs only via manual `workflow_dispatch`.
- Apply reviews a fresh plan and applies that exact plan in the same run.

## Non-goals

- Auto-apply on tag or push.
- Cross-run artifact fetching via Actions API.

## Constraints

- Same OIDC auth, Terraform version (`~> 1.5.0`), vars/secrets, and GCS backend as before.
- Plan artifacts retained 7 days.

## Approaches

- **A. One file, gate apply job** — `if: github.event_name == 'workflow_dispatch'`. One-line diff, but one workflow entry.
- **B. Two files (chosen)** — `terraform-plan.yml` and `terraform-apply.yml`. Separate history per workflow; apply re-plans fresh in its own run since artifacts don't cross runs.

## Design

- Delete `.github/workflows/terraform-plan-and-apply.yml`.
- `terraform-plan.yml`: triggers PR, push `main`, `workflow_dispatch`; jobs init (fmt check) → plan (upload artifact `terraform-plan-<sha>`, 7 days).
- `terraform-apply.yml`: trigger `workflow_dispatch` only (`environment` input); jobs init → plan `-out=tfplan` → apply `tfplan` in same run.
- Update `README.md` and `agents.md` sections describing the workflow.

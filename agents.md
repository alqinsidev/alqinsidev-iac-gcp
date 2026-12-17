# Agent Instructions for alqinsidev-iac-gcp

## GCP Project Constraints

- Billing: $300 GCP credit, valid for 3 months.
- Allowed: anything we deploy, as long as total spend stays under $300 by the end of month 3.
- Keep spend near zero.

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

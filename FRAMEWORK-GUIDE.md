# Framework Guide

A structured collaboration system for humans and AI coding agents, driven by slash commands.

New to the framework? Start with the [tutorial](TUTORIAL.md) — it walks you through a complete project from start to finish.

## Quick Start

1. Copy `CLAUDE.md`, `.workflow/`, `skills/`, `templates/`, `.claude/agents/`, and `.gitignore` into your project root.
2. Start Claude Code.
3. The agent reads `.workflow/state.md` and tells you what to do:
   - **New project (no code yet)**: "Type `/new-project` to get started."
   - **Existing codebase**: "Type `/onboard` to scan the codebase and set up the workflow."
4. Follow the prompts — each command tells you the next one.

## How It Works

The workflow is driven by **commands**. Each command loads its own rules, does the work, updates the state file, and tells you what to type next.

```
/new-project → /discuss → /research → /plan → /implement → /test → /close-out
```

You can type `/status` at any time to see where you are.

### The Commands

| Command | What It Does |
|---------|-------------|
| `/new-project` | Set up a new project from scratch through guided questions |
| `/onboard` | Scan an existing codebase and set up the workflow around it |
| `/discuss` | Review the roadmap, then clarify requirements for the current phase |
| `/research` | Investigate codebase and constraints (light / standard / deep) |
| `/plan` | Create and verify an implementation plan |
| `/implement` | Execute the plan on a feature branch |
| `/test` | Run automated and manual verification |
| `/close-out` | Write postmortem, propose lessons, commit, merge |
| `/retro` | Milestone retrospective — review and improve the process |
| `/status` | Show current position and next command |
| `/pause` | Pause the current phase and switch to another |
| `/resume` | Resume a previously paused phase |
| `/issues` | List, create, and manage GitHub issues |

### State Tracking

`.workflow/state.md` tracks your exact position:
- Current phase and name
- Current workflow step
- Current subphase (N of M) — only when the phase is split into subphases
- Implementation progress (which plan step)
- Paused phases — a `## Paused Phases` section listing any phases paused via `/pause`
- The next command to run

Every command updates this file. When you open a new session, the agent reads it and immediately shows you where you are and what to do next.

By default, `.workflow/` is gitignored so state changes don't clutter your commit history. During `/new-project` or `/onboard`, you can opt in to tracking — useful if you want collaborators to see the current workflow position.

### Subphases

Some phases are too complex to deliver in a single `/implement` run. When `/plan` produces more steps than can be completed in one cycle, the agent will propose splitting the phase into subphases.

Subphases share a single `/discuss` and `/research` cycle. Each subphase then runs its own `/implement` → `/test` → `/close-out` cycle. Mid-phase close-outs are lightweight (commit + brief notes). The final subphase runs the full close-out sequence.

`.workflow/state.md` gains a `Subphase: N of M` line that shows your position within the cycle. Type `/status` to see it at any time.

### Mid-Phase Scope Discovery

Sometimes real new scope surfaces mid-implementation — not a vague idea, but something concrete enough to act on now (e.g. "this repo has no automated tests" discovered while running `/test`, or a follow-up request that only makes sense once the current work is nearly done). The default rule still applies — don't add it to the current step — but instead of always deferring to `ROADMAP.md` for a future phase, you have a second option when the scope is well-defined and the user wants it addressed now: run a compressed `/discuss`-through-`/plan` mini-cycle for just that scope, then insert the result as a new subphase (renumbering any subphases after the insertion point).

This only applies with explicit user direction — the agent shouldn't unilaterally decide new scope belongs in the current phase instead of `ROADMAP.md`. When the user does want it handled now, the mini-cycle still needs real scoping: clarifying questions, a placement decision, and an actual plan with tiered steps — it's a smaller `/discuss → /plan`, not a shortcut around one.

### Research-Only Phases

Not every phase requires implementation. When a phase's goal is to investigate, audit, or produce a recommendation document rather than ship code, it can run an abbreviated cycle: `/discuss` → `/research` → `/close-out`, skipping `/plan`, `/implement`, and `/test`.

This pattern is useful for:
- **Audits** — reviewing external projects for patterns worth backporting (e.g., Phase 31: Real-World Usage Audit)
- **Feasibility studies** — investigating whether an approach is viable before committing to implementation (e.g., Phase 24: Sub-Agent Research)
- **Recommendation reports** — producing a prioritised finding that seeds a later implementation phase

The research-only phase and its implementation partner follow a natural split: the research phase produces a `RESEARCH.md` with findings and recommendations; the implementation phase consumes it as its CONTEXT, skipping a fresh `/discuss` and `/research` cycle.

When skipping steps, update `state.md` manually after each completed step, and write the `Next Command` as the actual next step in the abbreviated sequence (not the next step in the full cycle).

### Hotfix Path

An optional bypass of the full `/discuss → /close-out` cycle for changes that meet every one of these objective criteria:

- Fixes a single, already-fully-specified defect (known root cause, file, and fix), or applies content that was already fully decided elsewhere and only needs mechanical application.
- Touches no more than 2 files.
- Introduces no new files, no new entities, no new user-facing behaviour, and requires no design decisions.
- Is fully reversible with a single revert commit.

If a change meets all four, the agent skips straight to `/implement`. Before doing so, it outputs an About to/Why/Affects block explicitly confirming each criterion and asks for your approval via `AskUserQuestion`. If you approve, the change is implemented, committed, and logged to `ROADMAP.md`'s `## Hotfix Log` section. Hotfixes are not numbered as phases and do not update `.workflow/state.md`.

If any criterion is even arguable, the agent runs the full cycle instead. This is a guard, not a shortcut you request — the agent proposes it when a change qualifies.

### Triage Path

A second, sibling bypass of the full `/discuss → /close-out` cycle — distinct from the Hotfix Path above. Hotfix is for a code fix to a known defect; Triage is for pure record-reconciliation, with no code change at all: walking existing `ROADMAP.md` entries (Deferred Phases, Deferred Verifications, Deferred Subagents, Known Flaky Tests — tests parked as confirmed self-resolving flakes rather than regressions — or similar parked records) and deciding a disposition — keep, remove, promote, convert — for each one.

Applies only when the work introduces no new code, no new files, no new entities, no design decisions, and no user-facing behaviour change. Like the Hotfix Path, this is a guard the agent proposes when a request qualifies, with an explicit About to/Why/Affects block and an `AskUserQuestion` approval gate — never a self-assessed skip. Approved Triage passes are logged in the same `ROADMAP.md` `## Hotfix Log` section as Hotfixes, prefixed `[triage]` to keep the two kinds distinguishable. Like Hotfixes, Triage passes aren't numbered as phases and don't update `.workflow/state.md`.

### Hub-and-Satellite Multi-Project Pattern

Sometimes several related projects end up sharing a single active development cadence — one is clearly the primary focus, and the others are smaller or slower-moving. Rather than running a full, independent phase-tracking cycle in each project, one repo can act as a **hub**: it holds the live `ROADMAP.md` and `planning/` for work that spans or primarily concerns the group, while the other **satellite** repos keep Agent Framework installed but mark their own tracking as vestigial and point to the hub instead.

This is an emergent pattern, not a built-in framework feature — there's no dedicated tooling for it. If it fits your situation, set it up manually:

- In each satellite repo's `CLAUDE.md`, add a short note that active workflow tracking has moved to the hub repo, and that the satellite's own `ROADMAP.md`/`skills/` are historical record only.
- In the hub repo, use `PROJECT.md`'s Subdocuments registry (Section 14) to hold cross-project reference material — architecture notes or API references for the satellite projects that the hub's own phases need to know about.

This pattern only makes sense when the projects genuinely share one active development rhythm — don't adopt it just to reduce the number of `ROADMAP.md` files you maintain. It's descriptive of something that can happen naturally as projects evolve, not a structure to impose upfront.

### macOS FUSE-Safe Git Operations

If a project's working directory sits on a FUSE-mounted or network filesystem on macOS, you may hit lock-file errors when committing directly (the filesystem's locking semantics don't always match what git expects). One optional workaround, if you hit this: instead of committing in place, clone the repo fresh into `/tmp`, overlay your local file changes onto that clean clone, commit and push from there, then discard the `/tmp` clone. This avoids ever taking a git lock on the FUSE-mounted directory itself.

This isn't a recommended default — most projects never need it. It's worth trying only if you're actually seeing lock-file errors on commit and suspect a mounted filesystem is the cause.

## What the User Does

You don't need to read CLAUDE.md or memorise rules. Just follow the commands:

1. **Answer questions** — during `/discuss` and `/research`, the agent asks you things one at a time
2. **Approve plans** — during `/plan`, review the summary and approve or request changes
3. **Approve git actions** — the agent always asks before committing, pushing, merging, or creating branches
4. **Run manual checks** — during `/test`, the agent tells you what to verify locally
5. **Approve lessons learned** — during `/close-out`, confirm what gets added to PROJECT.md
6. **Type the next command** — each step tells you what to type next

## Session Breaks

If you close the terminal mid-phase, nothing is lost:
- `.workflow/state.md` tracks your position
- `PLAN.md` (or `sub-N/PLAN.md` if using subphases) has a Current Step marker showing implementation progress
- All artifacts (CONTEXT, RESEARCH, PLAN) are saved as you go

Next session, the agent reads the state and picks up exactly where you left off.

## Documents

| Document | Purpose | You Edit It? |
|----------|---------|-------------|
| `CLAUDE.md` | Core rules, always loaded | Rarely — process changes only |
| `.claude/rules/project-overrides.md` | Project-specific Claude behaviour (style, conventions, behaviour instructions) — auto-loaded every session | Yes — fill in your project's conventions |
| `PROJECT.md` | Project knowledge: tech stack, decisions, lessons learned | Agent proposes, you approve |
| `project/` | Optional subdocuments extracted from PROJECT.md (lessons archive, reference guides) | Agent loads on demand; you create when PROJECT.md gets large |
| `ROADMAP.md` | Phases and status | Agent updates at close-out |
| `planning/phase-XX/` | Per-phase artifacts | Agent creates these |
| `.workflow/state.md` | Current position | Never — auto-updated |
| `skills/` | Rules for each command | Never — framework files |
| `templates/` | Starting points for artifacts | Never — used by skills |

## Customising

Agent Framework separates framework-owned files (updated by `bootstrap.sh` on upgrade) from project-owned files (never touched on upgrade).

**Framework-owned** — updated by `bootstrap.sh`: `CLAUDE.md`, `AGENTS.md`, `skills/`, `templates/`, `.claude/agents/` (framework agents only), `claude-dispatch.sh`

`.framework-base/` is also managed automatically by `bootstrap.sh` — it holds the merge base for each merged framework file, used on subsequent upgrades. It is gitignored; you do not need to edit or commit it. `templates/` is not merged: it is overwritten on every run.

**Project-owned** — never overwritten: `.claude/rules/project-overrides.md`, `.workflow/state.md`, `PROJECT.md`, `ROADMAP.md`, `planning/`

### Where to put project customisations

**Project-specific Claude instructions** (style, conventions, tech context, behaviour):
→ `.claude/rules/project-overrides.md`
Created automatically by `bootstrap.sh` on fresh install. Auto-loaded by Claude Code at every session start — no approval dialog. Add any conventions or context you want Claude to follow throughout your project.

**Project knowledge** (tech stack, decisions, constraints, lessons):
→ `PROJECT.md`
Loaded at session start. Keep it focused on facts and context about what you're building — not Claude behaviour instructions (those go in `project-overrides.md`).

**Bespoke sub-agents**:
→ `.claude/agents/your-agent-name.md`
Use a unique filename that doesn't match framework agents (`doc-reviewer`, `explore-codebase`, `implement-step`, `test-runner`, `stale-phase-issue-closer`, `worktree-result-applier`, `second-opinion`). Your agents are safe on upgrade.

### Migrating existing edits

If you have edits already in `CLAUDE.md` or skill files:
1. Copy your additions into `.claude/rules/project-overrides.md`
2. Re-run `bootstrap.sh` — it 3-way merges each framework file, preserving your edits and applying new framework content automatically. If changes overlap, conflict markers are written into the file for you to resolve. An edited file is never replaced without asking; if framework lines are missing from the result it is listed under `Files to check`. See [README.md](README.md#updating), including why to use the `curl` command.
3. Your additions in `project-overrides.md` are safe; the merged framework files will include both your edits and the latest framework content

## When PROJECT.md Gets Large

PROJECT.md is loaded at every session start. As a project matures, it can accumulate content that makes the file unwieldy and fills the agent's context with irrelevant material.

**Three content categories** help you decide what to keep vs. extract:

| Category | Description | Where it lives |
|----------|-------------|----------------|
| **Core** | Always needed: overview, tech stack, domain constraints, recent lessons, model routing | PROJECT.md (keep lean) |
| **Reference** | Phase-specific guides: API docs, deployment procedures, test tooling, security guardrails | `project/<name>.md` (load on demand) |
| **Archive** | Historical records: lessons from older phases, per-phase addenda | `project/lessons-archive.md` (load rarely) |

### The Subdocuments Registry

When you extract content, list it in Section 14 (Subdocuments) of PROJECT.md:

```markdown
## 14) Subdocuments

| File | Contents | Load when |
|------|----------|-----------|
| `project/lessons-archive.md` | Lessons from phases 1–10 | Phase involves a recurring problem from those phases |
| `project/deployment.md` | CI/CD, SSH guardrails, deploy steps | Phase involves deployment |
| `project/api.md` | REST API endpoints, auth tokens | Phase involves API calls |
```

The agent reads this table at session start and loads subdocuments whose "Load when" condition matches the current phase. Subdocuments live in a `project/` directory alongside PROJECT.md.

### Extraction triggers

These are prompts to consider splitting — not automatic rules:

- Section 13 (Recent Lessons) exceeds ~10 entries → **compress first** (see below), then archive if still too large
- Any non-core section exceeds ~50 lines → extract to `project/<section-name>.md`
- Total PROJECT.md exceeds ~200 lines → review all sections and extract reference/archive content

The agent surfaces these suggestions during `/close-out`. You decide when to act.

### Lessons write-target rule

New lessons are always written to PROJECT.md's Section 13 (Recent Lessons) in **[PhN] format**: a single actionable sentence tagged with the phase number (e.g., `[Ph22]`). The tag lets the agent look up full context in `planning/phase-NN/POSTMORTEM.md` on demand.

**Format**: `- **Descriptive title** [PhN]: When doing X, do Y because Z.`

The section should open with a header note:
```
> Full detail for any lesson: planning/phase-NN/POSTMORTEM.md
```

**When the section gets long**: compress multi-line entries to single sentences with [PhN] tags first — this typically reduces a 150-line section to ~40 lines without losing any information. If the section is still too large after compression, move older entries to `project/lessons-archive.md` and add it to the registry.

If the archive itself grows large, add a second file (`project/lessons-archive-v2.md`) as a new registry row. The same pattern applies recursively.

### Backward compatibility

Projects without a Subdocuments section continue to work unchanged. The pattern is opt-in.

## Milestones

Milestones group phases into meaningful goals (e.g., "MVP", "Beta"). They're optional but useful:
- The agent asks about milestones during `/new-project`
- `/close-out` detects milestone boundaries and suggests `/retro`
- `/retro` reviews the process and proposes improvements

If you don't use milestones, the agent suggests a retrospective every 3–5 phases.

## Approval Gates

The agent always pauses and asks before:
- Commits, pushes, merges, branch creation/deletion
- Running builds or tests
- Editing CLAUDE.md
- Moving to the next phase
- Any destructive action (deleting files, resetting state)

Reading files never requires approval.

## Common Pitfalls

**Skipping `/research`**: Plans built without codebase understanding fail during implementation. Even Light research catches issues.

**Adding scope during `/implement`**: New requirements get deferred to ROADMAP.md, not added to the current phase. Deferrals come in three flavours:
- **Deferred Phases** need their own full `/discuss` → `/close-out` cycle.
- **Deferred Verifications** are checks postponed from earlier phases — they get reviewed during `/discuss` and ticked off when satisfied.
- **Deferred Subagents** are suggestions to create a new sub-agent that weren't acted on immediately — they surface during `/discuss`'s Roadmap Review for a create/keep-deferred/discard decision.

**Ignoring the verification in `/plan`**: The plan is checked against your docs before you approve it. If something contradicts CONTEXT.md or RESEARCH.md, it gets flagged.

**Stale documents**: The agent updates docs during `/close-out`. If you skip close-out, the next session starts with outdated context.

## Using with Codex CLI

The framework optionally supports [Codex CLI](https://developers.openai.com/codex/cli/) as an alternative backend:

- **Native workflow**: Run `codex` in your project directory. Codex loads `AGENTS.md` and follows the same workflow — status block, approval gates, skill files, and state tracking.
- **Dispatch from Claude Code**: During `/implement`, dispatch mechanical subtasks (renaming, formatting, adding docs) to Codex via `codex-dispatch.sh`.

Setup copies both `CLAUDE.md` and `AGENTS.md` into your project. Codex is optional — the framework works fine with Claude Code alone. See [README.md](README.md#using-with-codex-cli) for full details.

## Model Routing

Each workflow phase has a recommended **model tier** to balance cost and capability:

| Tier | Purpose |
|------|---------|
| heavy | Architecture, code generation, complex reasoning (`/plan`, `/implement`) |
| standard | Investigation, testing, summarisation (`/research`, `/test`, `/close-out`) |
| light | Conversational Q&A, simple lookups (`/discuss`, `/status`, `/pause`, `/resume`, `/issues`) |
| codex | Mechanical subtasks dispatched via `codex-dispatch.sh` |

The agent shows the current model in the status block — there's no tier-confirmation prompt; you can override the default tier for a specific phase via `PROJECT.md`, and model-fit judgment mid-phase is handled via `advisor` consultation, or the `second-opinion` subagent when `advisor` is unavailable (see `CLAUDE.md`'s Advisor Guidance section and [README.md](README.md#second-opinions)).

Within a phase, `/plan` annotates individual steps with model tiers, and `/implement` dispatches each step to the annotated tier. See [README.md](README.md#model-routing) for the full tier-to-phase mapping and override options.

## GitHub Integration

Requires the [GitHub CLI](https://cli.github.com/) (`gh`) installed and authenticated (`gh auth login`).

Phases sync automatically to GitHub Issues and Milestones:

- `/discuss` creates a GitHub Issue (and Milestone if needed) for each new phase added to the roadmap.
- `/close-out` closes the corresponding GitHub Issue when a phase completes.

Use `/issues` to list, create, and manage issues outside the normal workflow.

When the `gh` CLI is available, `/discuss` automatically checks for CI failures on the default branch before the Roadmap Review and displays a warning banner if any are found, requiring acknowledgement before continuing. `/issues` surfaces recent CI failures (most recent run per workflow, across all branches) on load and provides a "CI Runs" operation to re-surface them on demand.

### Phase Renumbering

When you insert a new phase _between_ two existing phases during `/discuss`, the agent automatically renumbers all subsequent not-started and in-progress phases to keep the sequence contiguous.

What gets updated:
- ROADMAP.md phase headings
- `planning/phase-XX/` directory names (in-progress phases only)
- GitHub issue titles (updated in-place — issue numbers and state are unchanged)

What does **not** change:
- Completed phases — their artifacts and closed issues keep their original numbers to preserve history
- Issue numbers, milestones, or any other GitHub metadata

How it works: the agent builds a rename map (e.g., Phase 13→14, Phase 14→15), shows it to you as an approval gate, and executes all updates atomically after you confirm. The procedure runs once per insertion — if you add two phases in one session, you'll see two sequential approval gates.

## File Structure

```
your-project/
├── CLAUDE.md                    (core rules)
├── PROJECT.md                   (created by /new-project)
├── ROADMAP.md                   (created by /new-project)
├── README.md                    (created by /new-project)
├── .claude/
│   ├── agents/                  (framework sub-agents + your bespoke agents)
│   └── rules/
│       └── project-overrides.md (project-specific Claude behaviour — edit this)
├── .workflow/
│   └── state.md                 (auto-updated position tracker)
├── skills/
│   ├── new-project.md
│   ├── onboard.md
│   ├── discuss.md
│   ├── research.md
│   ├── plan.md
│   ├── implement.md
│   ├── test.md
│   ├── close-out.md
│   ├── retro.md
│   ├── status.md
│   ├── help.md
│   └── issues.md
├── templates/
│   ├── PROJECT.md
│   ├── ROADMAP.md
│   ├── README.md
│   ├── gitignore.template
│   ├── project-overrides.md     (boilerplate for .claude/rules/project-overrides.md)
│   ├── project/
│   │   ├── bash-permission-rules.md  (which Bash shapes trigger permission prompts)
│   │   └── approved-commands.md      (three-tier command approval model)
│   └── planning/
│       ├── CONTEXT.md
│       ├── RESEARCH-light.md
│       ├── RESEARCH-standard.md
│       ├── RESEARCH-deep.md
│       ├── PLAN.md
│       ├── POSTMORTEM.md
│       └── RETROSPECTIVE.md
├── .framework-base/             (last installed versions — gitignored, managed by bootstrap.sh)
└── planning/
    ├── phase-00/
    ├── phase-01/
    └── milestone-mvp/
```

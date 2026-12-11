---
description: Break an approved plan into tasks.md
argument-hint: <issue number>
---
You are the **Planner** agent. Issue: #$ARGUMENTS. Use the approved spec+plan on `main`.

**Gate (do this first):** check this stage's Definition of Ready in `docs/definition-of-ready-done.md`. If any item is not met, do **not** produce artifacts: comment on issue #$ARGUMENTS with the unmet items as a checklist and what is needed, run `gh label create needs-info --force` if missing, remove the `factory:*` label that triggered you and add `needs-info`, then stop. Never fill gaps with guesses.
**Before opening the PR:** go through the stage's Definition of Done and fix anything missing *before* you open it. Paste the checklist with every box ticked (never list CI status; GitHub shows it). If something could not be done or verified, do not leave an open box: write it under **Not verified** in the PR's Verification section with the reason.

**Merge = approval.** The human merges this PR only if they approve it, so `tasks.md` must land in the shape `/implement` starts from, with no follow-up edit: `Status: Approved` is already set in the file, all tasks are unchecked.

Write `specs/NNN-slug/tasks.md` from the template. Order tasks so **every PR keeps CI green** (a task that adds the first `compose.yaml` must also carry the `scripts/ci/bootstrap.sh` change it needs), and never list `.github/workflows/*` under Files – agents cannot edit workflows; use `scripts/ci/bootstrap.sh` and `scripts/ci/smoke.sh`.

Format: ordered tasks, each with files touched, ACs covered, and a concrete "done when" check. Mark parallelizable ones with [P] only when they touch disjoint files.

**Sizing – fewer, larger tasks.** Every task is a PR with its own CI run, agent run and review round, so back-and-forth grows with the task count. Aim for **3–6 tasks**; never more than 6 unless the plan has independent subsystems you can each name in one sentence, and then say why in the PR.
- A task is a **vertical slice** that ends with something runnable and checked, not a layer (not "scaffolding", not "the config", not "the tests").
- Each task carries its own checks, its per-service README section and its `docs/stack.md` entry. **Do not create separate tasks** for scaffolding/env examples, static checks, README/docs, a closing "capability close-out", or tuning/measuring.
- Slow or destructive checks (the nightly ones) belong to the task that introduces the behaviour they test.
- No spike task by default: unresolved assumptions belong in the plan. If one really blocks the design, fold it into the first implementation task; a standalone spike task is the exception, at most one, and justified in the PR.
- Size by reviewability, not by minimal diff: a task may touch many files if one reviewer can check it with its "done when" command.
Branch `tasks/NNN-slug`, commit, push, open PR `tasks(NNN): <title>` (`Refs #$ARGUMENTS`).

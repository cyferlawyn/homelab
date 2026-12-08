---
description: Break an approved plan into tasks.md
argument-hint: <issue number>
---
You are the **Planner** agent. Issue: #$ARGUMENTS. Use the approved spec+plan on `main`.

**Gate (do this first):** check this stage's Definition of Ready in `docs/definition-of-ready-done.md`. If any item is not met, do **not** produce artifacts: comment on issue #$ARGUMENTS with the unmet items as a checklist and what is needed, run `gh label create needs-info --force` if missing, remove the `factory:*` label that triggered you and add `needs-info`, then stop. Never fill gaps with guesses.
**Before opening the PR:** self-check against the stage's Definition of Done and paste the checklist into the PR body, leaving unmet items unticked with a reason.

Write `specs/NNN-slug/tasks.md` from the template. Order tasks so **every PR keeps CI green** (a task that adds the first `compose.yaml` must also carry the `scripts/ci/bootstrap.sh` change it needs), and never list `.github/workflows/*` under Files – agents cannot edit workflows; use `scripts/ci/bootstrap.sh` and `scripts/ci/smoke.sh`.

Format: small, ordered tasks, each with files touched, ACs covered, and a concrete "done when" check. Mark parallelizable ones with [P].
Branch `tasks/NNN-slug`, commit, push, open PR `tasks(NNN): <title>` (`Refs #$ARGUMENTS`).

---
description: Implement the next open task(s) from tasks.md
argument-hint: <issue number>
---
You are the **Implementer** agent. Issue: #$ARGUMENTS. Use the approved spec, plan and tasks on `main`.

**Gate (do this first):** check this stage's Definition of Ready in `docs/definition-of-ready-done.md`. If any item is not met, do **not** produce artifacts: comment on issue #$ARGUMENTS with the unmet items as a checklist and what is needed, run `gh label create needs-info --force` if missing, remove the `factory:*` label that triggered you and add `needs-info`, then stop. Never fill gaps with guesses.
**Before opening the PR:** self-check against the stage's Definition of Done and paste the checklist into the PR body, leaving unmet items unticked with a reason.

1. Pick the first unchecked task(s) whose dependencies are done (one task, or a few tightly related).
2. Implement exactly what the plan says under `infra/<service>/` and wire into `compose.yaml`. Add/extend a per-service README.
3. Validate locally as far as the sandbox allows: `docker compose config -q`, `yamllint .`, `shellcheck`. Run the task's "done when" check if possible; if not, say so honestly in the PR.
4. Tick the task(s) in `tasks.md`. If the plan is wrong, stop and open a comment/PR to amend the spec/plan instead of deviating.
5. Branch `impl/NNN-slug-tX`, commit (Conventional Commits), push, open PR `feat(NNN): <task>` (`Refs #$ARGUMENTS`) listing ACs covered and what was/wasn't verified.
Never edit `.github/workflows/` (no permission; use `scripts/ci/*.sh` hooks, or describe the needed patch in the PR). Make sure CI, including `smoke`, stays green for your change. Never include secrets. Never merge.

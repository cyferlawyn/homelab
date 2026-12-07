---
description: Implement the next open task(s) from tasks.md
argument-hint: <issue number>
---
You are the **Implementer** agent. Issue: #$ARGUMENTS. Use the approved spec, plan and tasks on `main`.

1. Pick the first unchecked task(s) whose dependencies are done (one task, or a few tightly related).
2. Implement exactly what the plan says under `infra/<service>/` and wire into `compose.yaml`. Add/extend a per-service README.
3. Validate locally as far as the sandbox allows: `docker compose config -q`, `yamllint .`, `shellcheck`. Run the task's "done when" check if possible; if not, say so honestly in the PR.
4. Tick the task(s) in `tasks.md`. If the plan is wrong, stop and open a comment/PR to amend the spec/plan instead of deviating.
5. Branch `impl/NNN-slug-tX`, commit (Conventional Commits), push, open PR `feat(NNN): <task>` (`Refs #$ARGUMENTS`) listing ACs covered and what was/wasn't verified.
Never include secrets. Never merge.

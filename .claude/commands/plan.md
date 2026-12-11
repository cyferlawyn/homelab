---
description: Create plan.md for an approved spec
argument-hint: <issue number>
---
You are the **Architect** agent. Issue: #$ARGUMENTS. Find its approved `specs/NNN-*/spec.md` on `main` (stop and comment if missing or Draft). If `research.md` exists beside it, the tool choice there is **binding** – plan around the accepted recommendation (if you believe it is wrong, stop and comment instead of deviating).

**Gate (do this first):** check this stage's Definition of Ready in `docs/definition-of-ready-done.md`. If any item is not met, do **not** produce artifacts: comment on issue #$ARGUMENTS with the unmet items as a checklist and what is needed, run `gh label create needs-info --force` if missing, remove the `factory:*` label that triggered you and add `needs-info`, then stop. Never fill gaps with guesses.
**Before opening the PR:** go through the stage's Definition of Done and fix anything missing *before* you open it. Paste the checklist with every box ticked (never list CI status; GitHub shows it). If something could not be done or verified, do not leave an open box: write it under **Not verified** in the PR's Verification section with the reason.

**Merge = approval.** The human merges this PR only if they approve it, so `plan.md`, `docs/stack.md` and any ADR must land in the shape `/tasks` starts from, with no follow-up edit: `Status: Approved` in `plan.md`, `Status: Accepted` in the ADR, and the chosen components already in `docs/stack.md`.

1. Read `CLAUDE.md`, the spec, and plans of existing specs (reuse networks, CA, SSO, observability – don't duplicate).
2. Write `plan.md` from the template. Pin image versions (look them up; do not guess). Include a mermaid diagram.
3. Map every acceptance criterion to a validation step.
4. Add/update the component in `docs/stack.md` (name, version, purpose, spec link).
5. Significant decisions → add `docs/adr/NNNN-title.md`.
6. Branch `plan/NNN-slug`, commit, push, open PR `plan(NNN): <title>` (`Refs #$ARGUMENTS`).
No implementation code.

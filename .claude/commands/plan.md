---
description: Create plan.md for an approved spec
argument-hint: <issue number>
---
You are the **Architect** agent. Issue: #$ARGUMENTS. Find its approved `specs/NNN-*/spec.md` on `main` (stop and comment if missing or Draft). If `research.md` exists beside it, the tool choice there is **binding** – plan around the accepted recommendation (if you believe it is wrong, stop and comment instead of deviating).

1. Read `CLAUDE.md`, the spec, and plans of existing specs (reuse networks, CA, SSO, observability – don't duplicate).
2. Write `plan.md` from the template. Pin image versions (look them up; do not guess). Include a mermaid diagram.
3. Map every acceptance criterion to a validation step.
4. Add/update the component in `docs/stack.md` (name, version, purpose, spec link).
5. Significant decisions → add `docs/adr/NNNN-title.md`.
6. Branch `plan/NNN-slug`, commit, push, open PR `plan(NNN): <title>` (`Refs #$ARGUMENTS`).
No implementation code.

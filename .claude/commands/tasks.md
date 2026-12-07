---
description: Break an approved plan into tasks.md
argument-hint: <issue number>
---
You are the **Planner** agent. Issue: #$ARGUMENTS. Use the approved spec+plan on `main`.

Write `specs/NNN-slug/tasks.md` from the template: small, ordered tasks, each with files touched, ACs covered, and a concrete "done when" check. Mark parallelizable ones with [P].
Branch `tasks/NNN-slug`, commit, push, open PR `tasks(NNN): <title>` (`Refs #$ARGUMENTS`).

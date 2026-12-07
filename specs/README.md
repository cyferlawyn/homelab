# Specs

Each feature lives in `specs/NNN-slug/` with up to four artifacts, produced by successive agent stages and each approved by a human merge:

| File | Stage | Content |
|------|-------|---------|
| `spec.md`  | `/spec`  | WHAT & WHY: user stories, requirements, acceptance criteria. No tech choices. |
| `research.md` | `/research` | Tool selection: weighted criteria, cited candidates, scored comparison, recommendation. Optional – only when the spec needs a tool choice. |
| `plan.md`  | `/plan`  | HOW: services, images, networks, volumes, secrets, trade-offs, test strategy. |
| `tasks.md` | `/tasks` | Ordered, independently verifiable tasks (T1, T2, ...), each with a done-check. |

Templates: `specs/_templates/`.

# Definition of Ready (DoR) and Definition of Done (DoD)

Agents enforce these. **Before** a stage runs, the agent checks that stage's DoR; if it fails, it stops, comments the gaps on the issue as a checklist, swaps the `factory:*` label for `needs-info`, and opens no PR. **Before** opening a PR, the agent self-checks the stage's DoD and pastes the checklist into the PR body, marking unmet items honestly. A human merge still decides.

## DoR – an issue is ready for `factory:spec` when
- [ ] **Outcome:** states the capability wanted and *why*, in one or two sentences.
- [ ] **Not a solution in disguise:** no tool/image/config is prescribed. If one is a hard requirement, it is marked `Fixed choice: <tool> – <reason>`.
- [ ] **Constraints:** listed explicitly (license, offline, resources, integrations) or `none`.
- [ ] **Success signals:** at least two, each observable with a command or behaviour ("`curl https://x` validates against the lab CA"), not adjectives ("secure", "fast").
- [ ] **Single capability:** it can be specified in one `spec.md` and delivered in a small chain of PRs. Otherwise split it.
- [ ] **Dependencies:** other capabilities it needs are named (issue/spec numbers) and are merged or in flight.
- [ ] **Research flag:** `Needs research: yes | no` is stated or clearly implied by an open tool choice.
- [ ] **Safe to publish:** no secrets, real hostnames or personal data.

## DoR – entry gates for later stages
| Stage | Ready when |
|-------|------------|
| `factory:research` | `spec.md` is on `main`, Status Approved, and its `NEEDS CLARIFICATION` items are resolved or explicitly deferred. |
| `factory:plan` | Spec Approved on `main`; if the spec needs research, `research.md` is merged and Accepted. |
| `factory:tasks` | `plan.md` is on `main`, every acceptance criterion has a validation step, `docs/stack.md` lists the chosen component. |
| `factory:implement` | `tasks.md` is on `main` and at least one unchecked task has all its dependencies done. |

## DoD per stage (the PR must satisfy)
**Rule for this list:** an item is only a checkbox if the agent can verify it *when it opens the PR*. Anything GitHub already shows (CI status, mergeability, review state) is never a checkbox. Agents paste the checklist with **every box ticked**; anything they could not do or verify is written under *Not verified* in the PR's Verification section with the reason, never left as an open box.

**Spec**
- [ ] Template complete; Status set; links the issue.
- [ ] Requirements are testable; every acceptance criterion says how it can be checked.
- [ ] No technology choices (unless an issue `Fixed choice`).
- [ ] Open questions are under `NEEDS CLARIFICATION`, none invented.
- [ ] `Needs research` is set.

**Research**
- [ ] 4–8 weighted criteria, derived from the spec and stack.
- [ ] 3–5 real candidates; every fact cited with URL and access date, unknowns marked `unverified`.
- [ ] Scored table, rejected candidates with the deciding reason.
- [ ] Recommendation with confidence, what would change it, risks and exit strategy.

**Plan**
- [ ] Every acceptance criterion maps to a validation step.
- [ ] Images pinned (looked up, not guessed); network, volumes, secrets and healthchecks described.
- [ ] Security and observability sections filled in; ADR added for significant decisions.
- [ ] `docs/stack.md` updated.

**Tasks**
- [ ] There are 3–6 tasks (more only with a stated reason); each is a vertical slice that names its files, the ACs it covers and a concrete "done when" check, and carries its own checks and README/`docs/stack.md` updates (no separate scaffolding, docs, static-check, close-out or tuning tasks).
- [ ] Every acceptance criterion is covered by at least one task; order respects dependencies.
- [ ] Any task that adds a service or changes CI behaviour includes its `scripts/ci/` hook change; no task lists `.github/workflows/*` under Files.

**Implementation (per PR)**
- [ ] Meets the constitution: pinned images, healthcheck, restart policy, logging config, no secrets, TLS.
- [ ] Touches no file under `.github/workflows/`; CI changes go through `scripts/ci/`.
- [ ] Per-service README updated; `tasks.md` ticked; `docs/stack.md` consistent.
- [ ] PR lists the ACs covered.
- Not a checkbox, but required: the PR's **Verification** section lists the commands run for the task's "done when" check and their results, and a **Not verified** list for anything that could not be run, with the reason. CI results are not repeated there; GitHub shows them.

## DoD – the story PR (`story/<spec dir>` → `main`, opened by `/finalize`)
- Task PRs were merged into the story branch automatically on green CI; this PR is the human review of the whole capability.
- The body lists every merged task, maps each acceptance criterion to its check, has the capability checklist below with every box the agent could verify from the diff ticked, and a **Not verified** list for the rest.
- Merge it with a **merge commit** (keeps the per-task history).

## DoD – the whole capability
- [ ] All tasks ticked and merged.
- [ ] Every acceptance criterion verified by an automated check or a documented manual step.
- [ ] `docs/stack.md` and docs reflect the final state; spec Status is Approved/Implemented.
- [ ] A fresh clone plus the documented bootstrap brings it up.

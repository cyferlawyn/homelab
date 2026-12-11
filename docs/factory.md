# The Software Factory

```mermaid
flowchart LR
  I[Issue: capability request] -->|label factory:spec| S[Spec agent → spec.md PR]
  S -->|human merges| RS[label factory:research → Researcher → research.md PR]
  RS -->|human merges = tool choice approved| P[label factory:plan → Architect → plan.md PR]
  P -->|human merges| T[label factory:tasks → Planner → tasks.md PR]
  T -->|human merges| M[label factory:implement → Implementer → commit on story branch]
  M -->|locally verified, next task| M
  M -->|all tasks committed: finalize agent| SP[story → main PR]
  SP -->|CI: lint, compose config, secret scan, smoke| C{green?}
  C -.red, max 2 tries.-> F[fix-ci agent] -.-> SP
  C -->|human merges, merge commit| D[main]
```

You act as product owner and approver; agents do all writing. Spec, research, plan and tasks PRs need your merge, and **merging is the approval**: each of those PRs already carries its document in the final state the next stage starts from (`Status: Approved` / `Accepted` set by the agent, `docs/stack.md` and ADR updated), so nothing needs editing after the merge. If you would not approve it, you do not merge it: comment `@claude` to have it revised. Implementation does not use PRs per task: the Implementer commits each task directly to the story branch after verifying it locally, and you review and merge the single story PR into `main`, where the whole story is tested rigorously.

## Quality gates
See [definition-of-ready-done.md](definition-of-ready-done.md). Each stage checks its Definition of Ready first (failing issues get `needs-info` and a checklist of gaps instead of a PR) and each PR carries a Definition of Done checklist.

## Self-healing CI
`factory-fix-ci.yml` runs when CI fails on a PR opened by a factory agent (branches `spec/`, `research/`, `plan/`, `tasks/`; and `story/`, so the story → `main` PR is covered too). The CI Fixer (`/fix-ci`) diagnoses the root cause, pushes a `fix(ci):` commit, and comments. After 2 attempts it stops, labels the PR `needs-info` and leaves it to a human. It must never disable checks or add broad allowlists. Caveats: `workflow_run` workflows only take effect once merged to `main`; the fixer cannot run gitleaks locally, so secret-scan fixes are verified by the next CI run.

## Workflow files are human-owned
The agents' GitHub App cannot push `.github/workflows/**` (GitHub refuses it without `workflows` permission). Keep it that way: an agent that could edit the pipeline could weaken its own checks. CI behaviour that agents need to change lives in `scripts/ci/bootstrap.sh` and `scripts/ci/smoke.sh`, which the generic `smoke` job runs when present.

## Docker access for agents (accepted risk)
Only the Implementer stage (`factory.yml`), the CI Fixer (`factory-fix-ci.yml`) and `@claude` mentions (`claude.yml`, for repo collaborators, e.g. "@claude dig into why smoke fails") may run `docker` (any subcommand) plus the bootstrap/smoke scripts, so they can reproduce failures and verify changes before opening a PR instead of discovering them in CI. The cost: an agent that can run containers can run arbitrary code on the runner, whose environment holds the Claude OAuth token and a write-scoped repo token. Mitigations: ephemeral runner, every PR needs a human merge, agents cannot edit workflows, and the prompts forbid privileged containers, socket/host mounts and credential passing (soft rules, not enforcement). If this ever feels too loose, narrow `--allowedTools` in `factory.yml` / `factory-fix-ci.yml` to the two `scripts/ci/*.sh` hooks and `docker compose logs`.

## Allowed shell commands
Agents run with an explicit `--allowedTools` list (`factory.yml` implement stage, `factory-fix-ci.yml`, `claude.yml`). Besides Docker and the CI hook scripts it allows anything under `scripts/` (so an agent can run the script it just wrote), plus `mkdir`, `mktemp`, `rm`, `cp`, `mv`, `touch`. Docker already permits arbitrary code on the runner (accepted risk, above), so this list is about avoiding wasted runs, not a security boundary. Pattern gotcha: `Bash(prefix:*)` only matches the prefix followed by a space (a whole command word), so `Bash(scripts/:*)` never matches `scripts/foo.sh`; use a glob (`Bash(scripts/*)`) for path prefixes. When a run reports "denied", list what was denied with the command in *Debugging a run* and add the missing prefix here.

## Debugging a run
Every agent run (`factory.yml`, `factory-fix-ci.yml`, `claude.yml`) uploads its full transcript as the artifact `agent-transcript-<run id>` (14 days). It can contain tool output, so treat it like logs: if the repo ever becomes public, so are the artifacts. The Implementer must end every run with a comment on the issue, and when it is blocked (e.g. a task needs a workflow change) it says what a human must do and adds `needs-info` instead of ending silently. To see which commands an agent was denied, download the artifact and run `jq '.[] | select(.type=="result") | .permission_denials' claude-execution-output.json`. Slow checks that need a workflow run through the human-owned `nightly.yml`, which executes `scripts/ci/nightly.sh`.

## Story branches and autonomous implementation
Spec, research, plan and tasks PRs go to `main` and need your merge: they are the decisions. Implementation is autonomous per issue and uses **direct commits**, not task PRs:
1. The first `/implement` run creates `story/<spec dir>` from `main`. Each run checks it out, merges `main` into it if it is behind, implements the next task, verifies it locally (lint, `docker compose config`, `scripts/ci/bootstrap.sh` + `scripts/ci/smoke.sh`, the task's done-check), ticks it in `tasks.md` and pushes **one commit per task** to the story branch. It never force-pushes and never pushes anything red.
2. After the agent step, `factory.yml` counts the unchecked tasks on the story branch and dispatches the next `implement` run, or `finalize` when none is left. It stops without dispatching when the issue is labelled `needs-info` or the run made no progress.
3. There is deliberately no CI and no review between tasks: in-between steps are lightly scrutinized, the story as a whole is not.
4. `finalize` (`/finalize`) opens **one** `story/...` → `main` PR with the task list, an AC-to-check map and the capability checklist. CI runs there for the first time; test the story rigorously (nightly, manual smoke) before you merge it with a **merge commit**.
5. A blocked task (needs a human, plan/spec conflict) ends with a comment and `needs-info` on the issue; the chain waits. After you resolve it, re-add `factory:implement` (or run Factory → implement manually).

**One-time setup:** the branch ruleset for `story/**` must **not** require CI checks or pull requests (the agent pushes there directly); keep protection on `main` only. `factory.yml` advances the chain itself (`Advance the story` step); `factory-merge.yml` and `factory-advance.yml` are gone.

**Known limits:** a failure that only appears in CI is first seen on the story PR, so the Implementer's local verification must mirror the CI steps exactly. If a run makes no progress or the issue is `needs-info`, the chain stops until you re-add `factory:implement`.

## Operating it
1. Create labels once: `factory:spec`, `factory:research`, `factory:plan`, `factory:tasks`, `factory:implement`, plus `needs-info`.
2. Open an issue with the *Lab capability request* template.
3. Add `factory:spec`; review/comment on the PR (use `@claude` in review comments to have it revised); merge only what you approve, since the merge is the approval.
4. If the spec says `Needs research: yes`, add `factory:research`. Merging the research PR is *your decision* on the tool; the Architect treats it as binding. Skip this stage when the tool is already fixed.
5. Repeat with the next label. After `factory:implement`, the chain runs on its own (see *Story branches and autonomous implementation*): each task is committed to the story branch and the next one starts, until the finalize agent opens the story → `main` PR for you. To run a stage manually, use Actions → Factory → Run workflow.

## Setup requirements
- Secret `CLAUDE_CODE_OAUTH_TOKEN` (already used by existing workflows).
- Branch protection on `main`: require PR, require CI, block direct pushes.
- **Known gotcha:** PRs created with the default `GITHUB_TOKEN` don't trigger other workflows (CI/review). Install the Claude GitHub App token path in `claude-code-action`, or use a PAT/GitHub App, so agent PRs get CI.

## Roadmap ideas
- Specialist reviewers (security, compose best practices) as extra review jobs.
- Self-hosted runner/VM so CI can truly bring the stack up with privileged networking.
- Eval: a regression suite of specs to measure prompt changes.

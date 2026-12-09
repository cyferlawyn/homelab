# The Software Factory

```mermaid
flowchart LR
  I[Issue: capability request] -->|label factory:spec| S[Spec agent → spec.md PR]
  S -->|human merges| RS[label factory:research → Researcher → research.md PR]
  RS -->|human merges = tool choice approved| P[label factory:plan → Architect → plan.md PR]
  P -->|human merges| T[label factory:tasks → Planner → tasks.md PR]
  T -->|human merges| M[label factory:implement → Implementer → code PR]
  M --> C[CI: lint, compose config, secret scan, smoke]
  C -.red, max 2 tries.-> F[fix-ci agent pushes fix] -.-> C
  C --> R[Claude review on PR]
  R -->|human merges| D[main]
  M -.next task.-> M
```

You act as product owner and approver; agents do all writing. Each arrow out of a PR is a human merge.

## Quality gates
See [definition-of-ready-done.md](definition-of-ready-done.md). Each stage checks its Definition of Ready first (failing issues get `needs-info` and a checklist of gaps instead of a PR) and each PR carries a Definition of Done checklist.

## Self-healing CI
`factory-fix-ci.yml` runs when CI fails on a PR opened by a factory agent (branches `spec/`, `research/`, `plan/`, `tasks/`, `impl/`). The CI Fixer (`/fix-ci`) diagnoses the root cause, pushes a `fix(ci):` commit, and comments. After 2 attempts it stops, labels the PR `needs-info` and leaves it to a human. It must never disable checks or add broad allowlists. Caveats: `workflow_run` workflows only take effect once merged to `main`; the fixer cannot run gitleaks locally, so secret-scan fixes are verified by the next CI run.

## Workflow files are human-owned
The agents' GitHub App cannot push `.github/workflows/**` (GitHub refuses it without `workflows` permission). Keep it that way: an agent that could edit the pipeline could weaken its own checks. CI behaviour that agents need to change lives in `scripts/ci/bootstrap.sh` and `scripts/ci/smoke.sh`, which the generic `smoke` job runs when present.

## Docker access for agents (accepted risk)
Only the Implementer stage (`factory.yml`), the CI Fixer (`factory-fix-ci.yml`) and `@claude` mentions (`claude.yml`, for repo collaborators, e.g. "@claude dig into why smoke fails") may run `docker` (any subcommand) plus the bootstrap/smoke scripts, so they can reproduce failures and verify changes before opening a PR instead of discovering them in CI. The cost: an agent that can run containers can run arbitrary code on the runner, whose environment holds the Claude OAuth token and a write-scoped repo token. Mitigations: ephemeral runner, every PR needs a human merge, agents cannot edit workflows, and the prompts forbid privileged containers, socket/host mounts and credential passing (soft rules, not enforcement). If this ever feels too loose, narrow `--allowedTools` in `factory.yml` / `factory-fix-ci.yml` to the two `scripts/ci/*.sh` hooks and `docker compose logs`.

## Debugging a run
Every agent run (`factory.yml`, `factory-fix-ci.yml`, `claude.yml`) uploads its full transcript as the artifact `agent-transcript-<run id>` (14 days). It can contain tool output, so treat it like logs: if the repo ever becomes public, so are the artifacts. The Implementer must end every run with a comment on the issue, and when it is blocked (e.g. a task needs a workflow change) it says what a human must do and adds `needs-info` instead of ending silently. To see which commands an agent was denied, download the artifact and run `jq '.[] | select(.type=="result") | .permission_denials' claude-execution-output.json`. Slow checks that need a workflow run through the human-owned `nightly.yml`, which executes `scripts/ci/nightly.sh`.

## Operating it
1. Create labels once: `factory:spec`, `factory:research`, `factory:plan`, `factory:tasks`, `factory:implement`, plus `needs-info`.
2. Open an issue with the *Lab capability request* template.
3. Add `factory:spec`; review/comment on the PR (use `@claude` in review comments to have it revise); merge.
4. If the spec says `Needs research: yes`, add `factory:research`. Merging the research PR is *your decision* on the tool; the Architect treats it as binding. Skip this stage when the tool is already fixed.
5. Repeat with the next label. After each merged implementation PR, `factory-advance.yml` starts the next task automatically (via `workflow_dispatch`, because label events from `GITHUB_TOKEN` don't trigger workflows). It stops when `tasks.md` has no unchecked tasks and comments on the issue. To run a stage manually, use Actions → Factory → Run workflow.

## Setup requirements
- Secret `CLAUDE_CODE_OAUTH_TOKEN` (already used by existing workflows).
- Branch protection on `main`: require PR, require CI, block direct pushes.
- **Known gotcha:** PRs created with the default `GITHUB_TOKEN` don't trigger other workflows (CI/review). Install the Claude GitHub App token path in `claude-code-action`, or use a PAT/GitHub App, so agent PRs get CI.

## Roadmap ideas
- Auto-advance labels when a stage PR merges.
- Specialist reviewers (security, compose best practices) as extra review jobs.
- Self-hosted runner/VM so CI can truly bring the stack up with privileged networking.
- Eval: a regression suite of specs to measure prompt changes.

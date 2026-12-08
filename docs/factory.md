# The Software Factory

```mermaid
flowchart LR
  I[Issue: capability request] -->|label factory:spec| S[Spec agent → spec.md PR]
  S -->|human merges| RS[label factory:research → Researcher → research.md PR]
  RS -->|human merges = tool choice approved| P[label factory:plan → Architect → plan.md PR]
  P -->|human merges| T[label factory:tasks → Planner → tasks.md PR]
  T -->|human merges| M[label factory:implement → Implementer → code PR]
  M --> C[CI: lint, compose config, secret scan, smoke]
  C --> R[Claude review on PR]
  R -->|human merges| D[main]
  M -.next task.-> M
```

You act as product owner and approver; agents do all writing. Each arrow out of a PR is a human merge.

## Quality gates
See [definition-of-ready-done.md](definition-of-ready-done.md). Each stage checks its Definition of Ready first (failing issues get `needs-info` and a checklist of gaps instead of a PR) and each PR carries a Definition of Done checklist.

## Operating it
1. Create labels once: `factory:spec`, `factory:research`, `factory:plan`, `factory:tasks`, `factory:implement`, plus `needs-info`.
2. Open an issue with the *Lab capability request* template.
3. Add `factory:spec`; review/comment on the PR (use `@claude` in review comments to have it revise); merge.
4. If the spec says `Needs research: yes`, add `factory:research`. Merging the research PR is *your decision* on the tool; the Architect treats it as binding. Skip this stage when the tool is already fixed.
5. Repeat with the next label. After each merged implementation PR, re-apply `factory:implement` (remove first) for the next task.

## Setup requirements
- Secret `CLAUDE_CODE_OAUTH_TOKEN` (already used by existing workflows).
- Branch protection on `main`: require PR, require CI, block direct pushes.
- **Known gotcha:** PRs created with the default `GITHUB_TOKEN` don't trigger other workflows (CI/review). Install the Claude GitHub App token path in `claude-code-action`, or use a PAT/GitHub App, so agent PRs get CI.

## Roadmap ideas
- Auto-advance labels when a stage PR merges.
- Specialist reviewers (security, compose best practices) as extra review jobs.
- Self-hosted runner/VM so CI can truly bring the stack up with privileged networking.
- Eval: a regression suite of specs to measure prompt changes.

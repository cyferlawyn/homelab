# Spec 010: Automated image and dependency update proposals
Status: Draft   ·   Issue: #46   ·   Needs research: yes

## Problem / Motivation
Every image in the lab is pinned by tag and digest, and some tool versions are pinned in scripts (for example the `step-cli` version used by the PKI scripts). Pinning gives reproducibility, but pins go stale silently: nobody notices when a newer release or a security fix appears upstream. Spec 001's plan names automated update watching as a follow-up, and the repo currently has only a partial, hand-maintained list of directories under update watch, so newly added services can be missed.

The lab needs a mechanism that notices newer upstream versions of pinned images and pinned tools and proposes the change as an ordinary pull request. The PR goes through the same CI and human review as any other change, so security fixes are applied deliberately instead of by surprise or never. Nothing is merged automatically.

## User stories
- As a lab operator, I want a pull request when a newer version of a pinned image exists, so that I learn about updates without polling upstream myself.
- As a lab operator, I want the tag and digest of an image updated together in the proposal, so that the pin stays internally consistent and never drifts to `latest` or a tag-only reference.
- As a reviewer, I want each update PR to run the existing CI (including smoke) before I look at it, so that I can see whether the update breaks the lab.
- As a lab operator, I want pinned tool versions in scripts proposed for update too (or the gap documented), so that tool pins do not become the forgotten half of the pinning policy.
- As a lab operator, I want known security advisories on pinned images surfaced on the update PR (or in an equivalent visible place), so that I can prioritise security fixes.
- As a service author, I want newly added services covered without editing a hand-kept list, so that a new `infra/<service>/compose.yaml` cannot silently escape update watching.
- As a lab operator, I want update PRs small and clearly titled, so that they fit the project's "small PRs" rule and can be reviewed quickly.

## Functional requirements
- FR-1: The capability detects newer upstream versions of every image pinned in the compose files included by the top-level `compose.yaml` (`infra/*/compose.yaml`) and proposes each update as a pull request.
- FR-2: An image update PR changes the tag and the digest together; a PR that changes only one of them (leaving a tag/digest mismatch) is not produced. If upstream re-publishes a new digest under an unchanged tag, a digest-only proposal is acceptable provided the digest matches the tag (see NEEDS CLARIFICATION 7).
- FR-3: Update PRs never introduce `latest` or an unpinned reference, and never remove the digest.
- FR-4: Update PRs trigger the project's existing CI, including the `smoke` job, without a human having to push to the branch or re-run it manually.
- FR-5: No update PR is merged automatically; every one needs normal human review and merge.
- FR-6: Tool versions pinned in scripts under `scripts/` (and other first-party files where a version is pinned, e.g. `step-cli`) are either detected and proposed for update, or each undetected pin is listed in documentation as a known gap with the manual procedure for checking it. The documentation names every such pin that exists at delivery time.
- FR-7: Known security advisories affecting the currently pinned version of an image are surfaced to the operator, for example as notes or labels on the update PR, or as a separate report. Where an advisory is fixed by a proposed update, that is visible on that PR. Images for which advisory data is unavailable are documented.
- FR-8: Coverage is derived from the repo contents (discovery by convention), not from a per-service list that must be edited when a service is added. If a hand-kept list is unavoidable, a CI check fails when a pinned image exists outside that list.
- FR-9: Update frequency, grouping of updates, and handling of major-version bumps are configured in version-controlled files in the repo. Defaults are documented.
- FR-10: Delivering or operating the mechanism requires no edits by agents under `.github/workflows/`. If the mechanism's own configuration must live under `.github/` (outside `workflows/`) or requires a repository setting, that is stated in the plan and applied by a human where agents lack permission.
- FR-11: Documentation describes what is watched, what is not, how often, how to adjust the policy, how to hold back a version (exclusion), how advisories are surfaced, and how to trigger a check manually.
- FR-12: Applying an update PR keeps the repo reproducible from a clean clone: `docker compose up -d` plus the documented bootstrap works with the updated pins.

## Non-functional requirements (security, availability, observability)
- NFR-1 (security): The mechanism uses only credentials and permissions that agents and CI are allowed to hold. No secrets are committed; any token it needs comes from repository secrets or git-ignored `.env` with a committed `*.example`.
- NFR-2 (security): The mechanism does not weaken the controls on the pipeline that checks it: it cannot change `.github/workflows/`, cannot merge, and its PRs get the same required checks as any other.
- NFR-3 (security): Anything the mechanism runs in the lab (if it runs there at all) follows the constitution: pinned image, healthcheck, restart policy, log driver config, resource-sane limits, no privileged mode, no Docker socket mount, and TLS for any endpoint it exposes.
- NFR-4 (licensing/hosting): The chosen tool is open source. A feature built into the repository host is acceptable only if it needs no separate SaaS account or paid service; research records the trade-off.
- NFR-5 (availability): Failure of the update mechanism never affects running lab services; the lab works offline once images are pulled.
- NFR-6 (observability): The operator can see when the last check ran and whether it succeeded; failures (unreachable registry, unparseable pin) are visible rather than silent.
- NFR-7 (efficiency): The mechanism produces a manageable number of PRs (grouping or rate limiting is available) and has negligible footprint on the lab host.
- NFR-8 (reproducibility): Configuration is in git and setup from a clean clone is documented, including any one-time manual repository setting a human must apply.

## Acceptance criteria (testable)
- AC-1: Given a pinned image deliberately set to an older release than the newest upstream release, a check run produces a PR (or, in dry-run, a report of the intended change) that edits tag and digest in the same diff. Check: run against a throwaway fixture or temporary older pin, inspect the diff, and assert the new digest corresponds to the new tag (`docker buildx imagetools inspect <image>:<tag>` or equivalent).
- AC-2: An update PR shows the same CI checks, including `smoke`, as a human-authored PR, without manual action. Check: inspect the checks on a real or fixture update PR.
- AC-3: No update PR is merged without a human. Check: the mechanism's configuration contains no auto-merge setting, and the PR stays open until a human merges it.
- AC-4: Every image reference in the included compose files is covered. Check: a script in `scripts/ci/` enumerates all image references and asserts each is within the mechanism's coverage; it fails if a newly added `infra/<service>/compose.yaml` image would not be covered.
- AC-5: Every tool-version pin in first-party scripts is either detected by the mechanism or listed as a known gap in the docs. Check: a script finds version pins in `scripts/` (e.g. `step-cli`) and asserts each is in the watched set or the documented gap list.
- AC-6: For a pinned image or fixture version with a known advisory, the advisory is visible to the operator (PR note, label, or report). Check: run against the fixture and show the output. If no live example exists at delivery, the step is documented as manual and listed under Not verified.
- AC-7: A proposal never contains `latest`, a tag without a digest, or a mismatched tag/digest pair. Check: a pinning lint in `scripts/ci/` runs on all PRs, including update PRs, and fails on such changes.
- AC-8: Policy settings (frequency, grouping, major-version handling, exclusions) live in version-controlled config and are documented. Check: the config file exists and the README describes each setting (docs check script).
- AC-9: Delivering PRs and a sample update PR touch no file under `.github/workflows/`. Check: `git diff --name-only main...HEAD` shows no such path.
- AC-10: A failed or skipped check run is visible to the operator. Check: simulate an unreachable registry or malformed pin and show the failure appears in logs, an issue/PR, or a status the operator sees.
- AC-11: A fresh clone plus the documented setup steps enables the mechanism, with every one-time manual step listed. Check: follow the README on a fresh clone and confirm the first check run happens.

## Out of scope
- Auto-merge of any update.
- Updating base images of images the lab builds itself, beyond what the chosen tool does by default.
- Application code dependencies (language package managers, etc.).
- Updating versions pinned in `.github/workflows/` (human-owned); may be a separate follow-up.
- Deploying updates to the running lab host (pulling and restarting); this spec only proposes changes in git.
- Notification channels beyond what the repository host already provides.

## NEEDS CLARIFICATION
1. **Hosting model.** Constraints say "self-hosted, no SaaS accounts" and also "must work with a GitHub-hosted repository". Is a feature built into the repository host (no extra account) acceptable, or must the watcher run as a container in the lab? Research will weigh both; the owner's preference would narrow the options.
2. **Cadence and volume.** What is an acceptable maximum number of open update PRs at once, and is weekly the right default (the existing watch config uses weekly)?
3. **Grouping.** One PR per image, or grouped (e.g. all patch-level updates together)? FR-9 allows either; the default must be chosen.
4. **Major versions.** Proposed by default, on a separate schedule/label, or held back until requested?
5. **Advisories with no fix yet.** Is a note/label on update PRs enough, or should an advisory on a currently pinned version with no update available also open a tracking issue?
6. **Scope of "tool versions".** Which pins beyond `step-cli` and compose images count (e.g. versions pinned in CI hook scripts)? FR-6 and AC-5 assume "all that exist at delivery".
7. **Digest-only refreshes.** Should a re-published digest under an unchanged tag trigger a PR, or only new tags?

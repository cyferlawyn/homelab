# Spec 004: Backup and restore for lab state
Status: Draft   ·   Issue: #45   ·   Needs research: yes

## Problem / Motivation
The lab keeps persistent state in named volumes and bind-mounted directories (the CA's intermediate key and issued-certificate database today, more with every later capability). Losing the host or a single volume currently means rebuilding the lab and re-trusting a new CA on every client device. The lab needs regular, automatic, encrypted backups of that state, with a documented and tested restore, so that losing a volume or the host is an inconvenience rather than the end of the lab. The CA root key is deliberately kept off the running host (spec 001, FR-6), so its backup and recovery needs its own explicit, separately documented path.

Dependencies: spec 001 (CA, #3, merged); lab DNS (#24, spec 002, in flight) for names; soft dependency on metrics (#40) for visibility of backup results.

## User stories
- As a lab operator, I want backups to run automatically on a schedule, so that I never depend on remembering to take them.
- As a lab operator, I want the data to back up to be discovered from configuration, so that a new service's data is not silently left unprotected.
- As a lab operator, I want to restore a service's state on a clean checkout by following documented steps, so that recovering from disk or host loss is predictable.
- As a lab operator, I want backups encrypted with a key kept outside the backup and outside git, so that a stolen or leaked backup does not expose CA keys or other secrets.
- As a lab operator, I want backups stored on a different disk or host on the LAN, so that a failure of the lab host's disk does not also destroy the backups.
- As a lab operator, I want configurable retention, so that old backups are removed and storage does not grow without bound.
- As a lab operator, I want the CA root key's backup and recovery documented separately from routine backups, so that the root of trust is recoverable without ever being exposed to the running lab.
- As a lab operator, I want to see whether the last backup succeeded or failed, so that silent backup failure does not go unnoticed.

## Functional requirements
- FR-1: A backup job runs on a configurable schedule as part of the Compose stack, with no manual per-run steps, and starts with the top-level `docker compose up -d` (from a clean clone plus documented bootstrap).
- FR-2: The set of data to back up covers the named volumes and bind-mounted state of all lab services and is derived from configuration kept in git, not an ad-hoc per-run argument. Adding a service's state to the backup requires a configuration change only, and the documentation says how.
- FR-3: Data is captured consistently: for a service whose state could be corrupted by copying while it is written, the documented procedure (e.g. a brief quiesce or an application-level export) is applied, or the limitation is stated per service.
- FR-4: Every backup is encrypted before it leaves the lab host. The encryption key is never stored in the backup, in git or in an image; it is provided through Docker secrets or a git-ignored file, with only a `*.example` placeholder committed.
- FR-5: Backups are written to a destination on a different disk or on another host on the LAN, configured outside git. No cloud service or SaaS account is required or used.
- FR-6: Retention is configurable (for example number of daily/weekly/monthly backups kept); backups beyond the retention policy are removed automatically.
- FR-7: Backup integrity can be checked: a documented command verifies that a stored backup is complete and decryptable with the key, without performing a full restore.
- FR-8: A documented restore procedure brings back the state of a single service, and of the whole lab, on a clean checkout of the repo, using only the backup destination and the externally held encryption key.
- FR-9: Routine backups never contain the CA root private key. The backup and recovery path of the CA root key (offline storage, its own protection, how to recover it, how to use it to rotate or replace the intermediate after loss) is documented in its own section, separate from routine backup and restore.
- FR-10: Recovery of the CA state (intermediate key, issued-certificate database, configuration) from a routine backup yields a CA with the same root fingerprint, so clients' existing trust remains valid.
- FR-11: The result of every backup run (success or failure, time, size or duration where available) is exposed in a form that the lab's observability capability can consume once it exists; until then it is visible in logs and via the job's exit status.
- FR-12: The backup job fails loudly: a failed or skipped backup produces a distinct failure signal (non-zero exit status, error log and, once metrics exist, a failure metric) rather than leaving the previous success looking current.
- FR-13: Any backup endpoint that uses TLS presents a certificate issued by the lab CA and is reached by its lab DNS name; no certificate verification is skipped.
- FR-14: The capability works offline once images are pulled and needs no internet access at run time.

## Non-functional requirements (security, availability, observability)
- NFR-1 (security): Backups at rest are unreadable without the key. The key, the repository and the backup destination are three separate places; compromise of the destination alone does not reveal state.
- NFR-2 (security): The backup job has least privilege: read-only access to the state it saves, write access only to the destination, no access to the CA root key, no Docker socket and no privileged containers unless the plan justifies it explicitly.
- NFR-3 (availability): The backup service has a healthcheck, a restart policy, a log driver config and a pinned image version, per the constitution. A backup run does not stop other lab services for longer than a documented, bounded time.
- NFR-4 (observability): Backup runs, their outcome and retention pruning are visible in logs; metrics and alerting hooks are added once the metrics capability exists (soft dependency on #40).
- NFR-5 (reproducibility): Configuration lives in git; a fresh clone plus documented bootstrap and the externally held key yield a working backup job and a working restore.
- NFR-6 (resources): Resource use suits a single homelab host; limits are set and backups do not noticeably degrade other services.
- NFR-7 (maintainability): A README section documents operation, destination configuration, key creation and storage, retention, restore, verification, and the separate root-key path.
- NFR-8 (security): Restore tests neither commit nor print the key or any secret in CI logs.

## Acceptance criteria (testable)
- AC-1: After `docker compose up -d` on a clean clone (plus documented bootstrap), the backup service reports `healthy` and has healthcheck, restart policy, log driver config and a pinned image (`docker compose ps` / `docker inspect`; `docker compose config` + CI lint).
- AC-2: A scheduled run happens without manual action: with a short schedule configured for the test, a new backup appears at the destination within the configured interval (automated check listing backups before and after).
- AC-3: Success and failure are visible: after a successful run, logs and status show success; after a forced failure (e.g. destination made unreachable) the run exits non-zero, logs an error and the last-success indicator does not advance (automated check). Once metrics exist, the same signals are exposed as metrics (checked then, recorded as a deferred check until #40 lands).
- AC-4: Configuration-driven coverage: with the default stack up, the backup contains the state of every service that declares persistent state (list of volumes/bind mounts from `docker compose config` compared with the backup contents, automated). Declaring state for an additional test service includes it in the next backup with only a configuration change.
- AC-5: Encryption: a backup at the destination cannot be read or restored without the key; listing or restoring with no key or a wrong key fails, and a search of the stored backup for a known plaintext canary string placed in a test volume finds nothing (automated check).
- AC-6: Key handling: `git ls-files` and `gitleaks` show no encryption key or password, only `*.example` placeholders; the key is not present at the backup destination (automated check).
- AC-7: CA restore test: starting from a state where the CA volume has been destroyed, restoring the CA state from a backup on a clean checkout yields a running, healthy CA with the same root fingerprint, and it can still issue a certificate that validates against the lab root with no `-k` (smoke test in CI via `scripts/ci/`).
- AC-8: Full restore procedure: following the documented steps on a clean checkout with only the destination and the key available restores a test service's data byte-for-byte (checksum comparison before and after, automated); a reviewer follows the whole-lab procedure once as a documented manual check.
- AC-9: Retention: with a policy of N backups configured, after more than N runs only the configured set remains at the destination (automated check).
- AC-10: Integrity verification: the documented verification command succeeds on an intact backup and fails on a deliberately corrupted or truncated one (automated check).
- AC-11: Destination separation: the documentation states the supported destination kinds (different local disk, other LAN host), and configuration validation rejects a destination located inside a backed-up volume (automated check where feasible, otherwise a documented manual check).
- AC-12: Root key separation: no routine backup contains the CA root private key (scripted search of a restored backup for the root key file/fingerprint returns nothing, consistent with spec 001 AC-7); the README has a distinct root-key backup/recovery section (CI check that the heading exists); a reviewer follows its steps once to confirm the root key can be recovered and used to verify or re-sign an intermediate (documented manual check).
- AC-13: TLS: where the backup mechanism uses or exposes TLS endpoints, they present lab-CA certificates and clients verify them with no `-k` (`curl --cacert <root.crt>` or equivalent, automated).
- AC-14: Offline operation: with outbound internet blocked (network without external egress), backup, verify, prune and restore all succeed (automated check as in spec 001 AC-6).
- AC-15: The README contains sections for operation, destination configuration, key creation and storage, retention, restore, verification and root-key handling (CI check that each heading exists).

## Out of scope
- Off-site or cloud backups.
- Bare-metal host recovery (OS, Docker engine and host configuration).
- Database-specific tooling beyond what the chosen tool offers.
- Automated backup of the CA root private key (it is handled by the separate documented path in FR-9, which is documentation, not routine automation).
- Disaster-recovery orchestration or automatic failover.
- Backing up the git repository itself (git is its own source of truth) or data that lives only on client devices.

## NEEDS CLARIFICATION
- Consistency: which lab services (now or planned) hold state that cannot be safely copied while running (e.g. databases, the CA's issued-certificate database)? Is a brief, bounded stop of such a service during backup acceptable, or must backup be online?
- Destination: is the first target a second local disk, another LAN host, or both? What access does the other host offer (the spec stays tool-neutral, but research needs to know)?
- Retention default: what default policy is wanted (e.g. 7 daily, 4 weekly, 6 monthly), and are there size budgets for the destination?
- Schedule and objectives: how often should backups run, and what data-loss window (RPO) and restore time (RTO) are acceptable?
- Key custody: where does the operator keep the encryption key outside the backup and git (password manager, printed copy, separate USB)? Should the docs require a second copy and state that backups are unrecoverable without the key?
- Root key storage: how is the offline root key currently held (medium, location), and is a second offline copy expected as part of the documented path?
- Metrics scope: should this spec require a defined set of backup metrics now, or only guarantee that outcomes are consumable once #40 lands (current wording: the latter)?

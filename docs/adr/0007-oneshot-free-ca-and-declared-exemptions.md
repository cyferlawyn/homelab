# ADR 0007: Derived CA image instead of an init container; label-declared alert exemptions
Status: Accepted   ·   Date: 2026-12-11   ·   Spec: [011](../../specs/011-healthy-lab-hygiene/spec.md)

## Context
A healthy lab raises always-firing alerts (the CA's 24 h server certificate, one-shot containers) and leaves an exited `step-ca-init` container behind (issues #123, #124). The one-shot exists only to chown the `step-ca-db` volume for the unprivileged CA. Fixes must keep the CA non-root, read-only and capability-free, work for existing labs without wiping the volume, and keep real failures alerting.

## Decision
1. **Derived image** `homelab/step-ca` (same pinned upstream digest) creates `/home/step/db` owned by `step`; a new named volume inherits that ownership; `step-ca-init` is removed.
2. **Self-renewed certificates** are marked at the probe with the target label `self_renewed="true"`; expiry rules select `self_renewed!="true"`. The metric is kept.
3. **One-shot services** carry the Compose label `lab.oneshot: "true"`, exported by Telegraf as `lab_oneshot`; `ContainerDown` ignores such a service only after a clean exit (code 0).
4. Rule expressions never contain job, instance or service names; a CI check enforces this.

## Consequences
- + No container left after `up --wait`; one root container less; no extra step in the quick start.
- + New one-shots and new short-lived-certificate endpoints need only a label, no rule edit.
- + A failed one-shot and a failed CA still alert.
- − A local image to build and keep current (Dependabot `docker` entry added, as for coredns).
- − The CA's own certificate expiry is no longer watched directly; failure surfaces as `ProbeFailed`.
- − Ownership copy-up behavior is platform dependent and is proven by a spike task before the old mechanism is removed.

## Alternatives
Removing the one-shot after it ran, a bind-mounted host directory, running as root or adding capabilities, a name-based rule exclusion, dropping the CA expiry metric, silencing in Alertmanager: see plan 011.

#!/usr/bin/env bash
# Spec 004 AC-11: no TLS verification is switched off in the monitoring configs and scripts.
# Searches infra/monitoring, infra/*/monitoring.yml and scripts/monitoring-* for `-k`, `--insecure`,
# `insecure_skip_verify`, `skip_verify` and `no-check-certificate`.
# Excluded: this script (it holds the pattern list) and scripts/monitoring-render.sh (it is the
# validator that rejects those settings in scrape files, so it names them).
# Usage: monitoring-check-tls.sh [root-dir]   (default: repository root; a test passes a copy)
set -euo pipefail
root=${1:-"$(dirname "${BASH_SOURCE[0]}")/.."}
cd "$root"

pattern='(^|[[:space:]"])(-k|--insecure|--no-check-certificate|no-check-certificate)([[:space:]"]|$)|skip_verify'

targets=()
[ -d infra/monitoring ] && targets+=(infra/monitoring)
for f in infra/*/monitoring.yml scripts/monitoring-*; do
  [ -e "$f" ] || continue
  case "$f" in
    scripts/monitoring-check-tls.sh | scripts/monitoring-render.sh) continue ;;
  esac
  targets+=("$f")
done

hits=$(grep -rnHE -e "$pattern" "${targets[@]}" || true)
if [ -n "$hits" ]; then
  echo "FAIL TLS verification disabled:"
  echo "$hits"
  exit 1
fi
echo "ok   no -k, --insecure, insecure_skip_verify, skip_verify or no-check-certificate in ${#targets[@]} target(s)"

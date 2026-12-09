#!/usr/bin/env bash
# Render the monitoring configuration (spec 004, FR-6, FR-9, NFR-7, NFR-8).
#
# Inputs
#   infra/*/monitoring.yml                     per-service Prometheus scrape-config files (not infra/monitoring)
#   infra/monitoring/rules/*.rules.yml.tmpl    rule templates with @MON_*@ placeholders
#   infra/monitoring/alertmanager.yml.tmpl     Alertmanager config with @ALERT_EMAIL_*@ placeholders
#   .env / environment                         thresholds (environment wins; defaults match .env.example)
# Outputs (git-ignored, mounted read-only by Prometheus and Alertmanager)
#   infra/monitoring/rendered/scrape.d/<service>.yml
#   infra/monitoring/rendered/rules/<name>.rules.yml
#   infra/monitoring/rendered/alertmanager.yml
# Files are replaced one by one (temp file + rename) and only when their content changed, so the
# script is idempotent and stale files are removed. Everything is validated before anything is written.
# Exits non-zero for a scrape file with insecure_skip_verify or a tls_config without ca_file, and for
# malformed threshold values.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

moncfg=infra/monitoring
outdir=$moncfg/rendered

fail() {
  echo "monitoring-render: $*" >&2
  exit 1
}

# Environment variables win over .env; .env is parsed as plain KEY=VALUE (never sourced).
env_get() {
  local key=$1 default=$2 val=""
  if [ -n "${!key+x}" ]; then
    printf '%s' "${!key}"
    return
  fi
  if [ -f .env ]; then
    val=$(grep -E "^${key}=" .env | tail -n 1 | cut -d= -f2- || true)
    val=${val%\"}
    val=${val#\"}
  fi
  printf '%s' "${val:-$default}"
}

down_for=$(env_get MON_DOWN_FOR 2m)
warn_days=$(env_get MON_CERT_WARN_DAYS 10)
crit_days=$(env_get MON_CERT_CRIT_DAYS 3)
disk_ratio=$(env_get MON_DISK_USED_RATIO 0.85)
predict_hours=$(env_get MON_DISK_PREDICT_HOURS 24)
eval_interval=$(env_get MON_EVAL_INTERVAL 15s)
mail_from=$(env_get ALERT_EMAIL_FROM alerts@lab.internal)
mail_to=$(env_get ALERT_EMAIL_TO admin@lab.internal)

dur_re='^[1-9][0-9]*(ms|s|m|h|d|w)$'
int_re='^[1-9][0-9]*$'
ratio_re='^(0\.[0-9]*[1-9][0-9]*|1(\.0+)?)$'
mail_re='^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+$'
[[ $down_for =~ $dur_re ]] || fail "MON_DOWN_FOR='$down_for' is not a duration such as 2m"
[[ $eval_interval =~ $dur_re ]] || fail "MON_EVAL_INTERVAL='$eval_interval' is not a duration such as 15s"
[[ $warn_days =~ $int_re ]] || fail "MON_CERT_WARN_DAYS='$warn_days' is not a positive integer"
[[ $crit_days =~ $int_re ]] || fail "MON_CERT_CRIT_DAYS='$crit_days' is not a positive integer"
[ "$warn_days" -gt "$crit_days" ] || fail "MON_CERT_WARN_DAYS ($warn_days) must be larger than MON_CERT_CRIT_DAYS ($crit_days)"
[[ $disk_ratio =~ $ratio_re ]] || fail "MON_DISK_USED_RATIO='$disk_ratio' must be a ratio above 0 and at most 1"
[[ $predict_hours =~ $int_re ]] || fail "MON_DISK_PREDICT_HOURS='$predict_hours' is not a positive integer"
[[ $mail_from =~ $mail_re ]] || fail "ALERT_EMAIL_FROM='$mail_from' is not an email address"
[[ $mail_to =~ $mail_re ]] || fail "ALERT_EMAIL_TO='$mail_to' is not an email address"

# Reject insecure TLS settings in a scrape file (FR-9, AC-11): insecure_skip_verify anywhere, and any
# tls_config that does not set ca_file (inline `{ ca_file: ... }` or a nested key).
check_scrape_file() {
  local src=$1
  if grep -qiE 'insecure_skip_verify|skip_verify' "$src"; then
    fail "$src: insecure_skip_verify is not allowed; verify against the lab root with tls_config.ca_file"
  fi
  awk -v src="$src" '
    function indent(s) { match(s, /^ */); return RLENGTH }
    function finish() {
      if (inblock && !found) { bad = 1; printf "monitoring-render: %s:%d: tls_config without ca_file\n", src, start > "/dev/stderr" }
      inblock = 0
    }
    /^[[:space:]]*#/ { next }
    {
      if (inblock && $0 !~ /^[[:space:]]*$/ && indent($0) <= base) finish()
      if (inblock && $0 ~ /ca_file[[:space:]]*:[[:space:]]*[^[:space:]#]/) found = 1
      if ($0 ~ /tls_config[[:space:]]*:/) {
        finish()
        inblock = 1; found = 0; start = NR; base = indent($0)
        if ($0 ~ /ca_file[[:space:]]*:[[:space:]]*[^[:space:]#}]/) found = 1
      }
    }
    END { finish(); exit bad }
  ' "$src" || exit 1
}

shopt -s nullglob
scrape_srcs=()
for src in infra/*/monitoring.yml; do
  [ "$src" = "$moncfg/monitoring.yml" ] && continue
  scrape_srcs+=("$src")
done
rule_tmpls=("$moncfg"/rules/*.rules.yml.tmpl)
[ "${#rule_tmpls[@]}" -gt 0 ] || fail "no rule templates in $moncfg/rules"
[ -f "$moncfg/alertmanager.yml.tmpl" ] || fail "$moncfg/alertmanager.yml.tmpl is missing"

for src in "${scrape_srcs[@]}"; do
  check_scrape_file "$src"
done

# Fill the @NAME@ placeholders of a template (plain string replacement, values are validated above).
fill() {
  local content
  content=$(cat "$1")
  content=${content//@MON_DOWN_FOR@/$down_for}
  content=${content//@MON_EVAL_INTERVAL@/$eval_interval}
  content=${content//@MON_CERT_WARN_DAYS@/$warn_days}
  content=${content//@MON_CERT_CRIT_DAYS@/$crit_days}
  content=${content//@MON_DISK_USED_RATIO@/$disk_ratio}
  content=${content//@MON_DISK_PREDICT_HOURS@/$predict_hours}
  content=${content//@ALERT_EMAIL_FROM@/$mail_from}
  content=${content//@ALERT_EMAIL_TO@/$mail_to}
  printf '%s\n' "$content"
}

mkdir -p "$outdir/scrape.d" "$outdir/rules"
tmpdir=$(mktemp -d "$outdir/.tmp.XXXXXX")
trap 'rm -rf "$tmpdir"' EXIT

scrape_out=()
for src in "${scrape_srcs[@]}"; do
  dir=${src#infra/}
  dir=${dir%%/*}
  { echo "# Generated by scripts/monitoring-render.sh (spec 004) from $src. Do not edit; git-ignored."; cat "$src"; } \
    >"$tmpdir/scrape-$dir.yml"
  scrape_out+=("$dir.yml")
done

rules_out=()
for tmpl in "${rule_tmpls[@]}"; do
  base=${tmpl##*/}
  base=${base%.tmpl}
  { echo "# Generated by scripts/monitoring-render.sh (spec 004) from $tmpl. Do not edit; git-ignored."; fill "$tmpl"; } \
    >"$tmpdir/rules-$base"
  if grep -q '@[A-Z_]*@' "$tmpdir/rules-$base"; then
    fail "$tmpl: unresolved placeholder: $(grep -o '@[A-Z_]*@' "$tmpdir/rules-$base" | head -n 1)"
  fi
  rules_out+=("$base")
done

{ echo "# Generated by scripts/monitoring-render.sh (spec 004) from $moncfg/alertmanager.yml.tmpl. Do not edit; git-ignored."
  fill "$moncfg/alertmanager.yml.tmpl"; } >"$tmpdir/alertmanager.yml"
if grep -q '@[A-Z_]*@' "$tmpdir/alertmanager.yml"; then
  fail "alertmanager.yml.tmpl: unresolved placeholder: $(grep -o '@[A-Z_]*@' "$tmpdir/alertmanager.yml" | head -n 1)"
fi

# Install a file only when its content changed; keeps inodes of bind-mounted files stable.
install_if_changed() {
  local from=$1 to=$2
  if ! cmp -s "$from" "$to" 2>/dev/null; then
    chmod 0644 "$from"
    mv -f "$from" "$to"
  fi
}

# Remove files in $1 whose name is not in the remaining arguments.
prune() {
  local dir=$1 existing keep k
  shift
  for existing in "$dir"/*; do
    [ -e "$existing" ] || continue
    keep=0
    for k in "$@"; do
      [ "${existing##*/}" = "$k" ] && keep=1
    done
    [ "$keep" -eq 1 ] || rm -f "$existing"
  done
}

for f in "${scrape_out[@]:-}"; do
  [ -n "$f" ] || continue
  install_if_changed "$tmpdir/scrape-$f" "$outdir/scrape.d/$f"
done
prune "$outdir/scrape.d" "${scrape_out[@]:-}"
for f in "${rules_out[@]}"; do
  install_if_changed "$tmpdir/rules-$f" "$outdir/rules/$f"
done
prune "$outdir/rules" "${rules_out[@]}"
install_if_changed "$tmpdir/alertmanager.yml" "$outdir/alertmanager.yml"

echo "monitoring-render: wrote $outdir (${#scrape_out[@]} scrape files, ${#rules_out[@]} rule files, alertmanager.yml)"

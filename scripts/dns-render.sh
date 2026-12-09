#!/usr/bin/env bash
# Render infra/coredns/rendered/lab.hosts from infra/coredns/records.txt (names, versioned)
# and the host addresses in .env (git-ignored). Spec 002, FR-3/FR-4.
# Atomic (temp file + rename) and idempotent. Exits non-zero on an invalid name or address.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

records=infra/coredns/records.txt
outdir=infra/coredns/rendered
out=$outdir/lab.hosts

# Environment variables win over .env; .env is parsed as plain KEY=VALUE (never sourced).
env_get() {
  local key=$1 val=""
  if [ -n "${!key+x}" ]; then
    printf '%s' "${!key}"
    return
  fi
  if [ -f .env ]; then
    val=$(grep -E "^${key}=" .env | tail -n 1 | cut -d= -f2- || true)
    val=${val%\"}
    val=${val#\"}
  fi
  printf '%s' "$val"
}

ipv4=$(env_get LAB_HOST_IPV4)
ipv6=$(env_get LAB_HOST_IPV6)
ipv4=${ipv4:-127.0.0.1}

valid_ipv4() {
  local ip=$1 o
  [[ $ip =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || return 1
  local IFS=.
  for o in $ip; do
    [ $((10#$o)) -le 255 ] || return 1
  done
}

valid_ipv6() {
  [[ $1 == *:* && $1 =~ ^[0-9A-Fa-f:.]+$ && $1 != *:::* ]]
}

valid_name() {
  [[ ${#1} -le 253 ]] &&
    [[ $1 =~ ^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+lab\.internal$ ]]
}

if ! valid_ipv4 "$ipv4"; then
  echo "dns-render: invalid LAB_HOST_IPV4: '$ipv4'" >&2
  exit 1
fi
if [ -n "$ipv6" ] && ! valid_ipv6 "$ipv6"; then
  echo "dns-render: invalid LAB_HOST_IPV6: '$ipv6'" >&2
  exit 1
fi

mkdir -p "$outdir"
tmp=$(mktemp "$outdir/.lab.hosts.XXXXXX")
trap 'rm -f "$tmp"' EXIT

count=0
while IFS= read -r line || [ -n "$line" ]; do
  line=${line%%#*}
  line=${line//[[:space:]]/}
  [ -n "$line" ] || continue
  if ! valid_name "$line"; then
    echo "dns-render: invalid name in $records: '$line'" >&2
    exit 1
  fi
  echo "$ipv4 $line" >>"$tmp"
  if [ -n "$ipv6" ]; then
    echo "$ipv6 $line" >>"$tmp"
  fi
  count=$((count + 1))
done <"$records"

if [ "$count" -eq 0 ]; then
  echo "dns-render: no names in $records" >&2
  exit 1
fi

chmod 0644 "$tmp"
mv -f "$tmp" "$out"
trap - EXIT
echo "dns-render: wrote $out ($count names)"

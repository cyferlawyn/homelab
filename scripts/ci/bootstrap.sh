#!/usr/bin/env bash
# CI hook: runs before `docker compose up` in the smoke job. Agents may edit this
# (workflow files are human-owned), e.g. to run capability bootstrap scripts.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."

# Spec 001: create the PKI (root key goes to PKI_OFFLINE_DIR outside the repo).
if [ -x scripts/pki-bootstrap.sh ]; then
  ./scripts/pki-bootstrap.sh
fi

# Spec 002: CI .env (host IP = runner's primary address) and the rendered hosts file.
# The runner's .env is throw-away and git-ignored. Plain assignments only, no secrets.
if [ -x scripts/dns-render.sh ]; then
  host_ip=$(ip -4 route get 1.1.1.1 | sed -n 's/.* src \([0-9.]*\).*/\1/p' | head -n 1)
  if [ -z "$host_ip" ]; then
    echo "bootstrap: cannot determine the runner's primary IPv4 address" >&2
    exit 1
  fi
  {
    if [ -f .env ]; then
      grep -vE '^(LAB_HOST_IPV4|DNS_BIND_ADDR|DNS_ALLOWED_CIDR)=' .env || true
    fi
    echo "LAB_HOST_IPV4=$host_ip"
    echo "DNS_BIND_ADDR=$host_ip"
    echo "DNS_ALLOWED_CIDR=172.31.53.0/24"
  } >.env.ci.tmp
  mv -f .env.ci.tmp .env
  ./scripts/dns-render.sh
fi

# Spec 003: ingress binds the runner IP (same as DNS); render routes and lab-pki aliases.
if [ -x scripts/ingress-render.sh ]; then
  host_ip=$(ip -4 route get 1.1.1.1 | sed -n 's/.* src \([0-9.]*\).*/\1/p' | head -n 1)
  if [ -z "$host_ip" ]; then
    echo "bootstrap: cannot determine the runner's primary IPv4 address" >&2
    exit 1
  fi
  {
    if [ -f .env ]; then
      grep -vE '^INGRESS_BIND_ADDR=' .env || true
    fi
    echo "INGRESS_BIND_ADDR=$host_ip"
  } >.env.ci.tmp
  mv -f .env.ci.tmp .env
  ./scripts/ingress-render.sh
fi

# Spec 004: monitoring defaults in the CI .env (plain assignments, no secrets), then the rendered
# scrape files, rules and Alertmanager config that Prometheus/Alertmanager mount read-only.
if [ -x scripts/monitoring-render.sh ]; then
  {
    if [ -f .env ]; then
      grep -vE '^(METRICS_RETENTION_DAYS|MON_DOWN_FOR|MON_CERT_WARN_DAYS|MON_CERT_CRIT_DAYS|MON_DISK_USED_RATIO|MON_DISK_PREDICT_HOURS|MON_EVAL_INTERVAL|MON_NET_SUBNET|MON_NODE_ADDR|DOCKER_SOCK_GID|ALERT_EMAIL_FROM|ALERT_EMAIL_TO)=' .env || true
    fi
    echo "METRICS_RETENTION_DAYS=15"
    echo "MON_DOWN_FOR=2m"
    echo "MON_CERT_WARN_DAYS=10"
    echo "MON_CERT_CRIT_DAYS=3"
    echo "MON_DISK_USED_RATIO=0.85"
    echo "MON_DISK_PREDICT_HOURS=24"
    echo "MON_EVAL_INTERVAL=15s"
    echo "MON_NET_SUBNET=172.31.54.0/24"
    echo "MON_NODE_ADDR=172.31.54.1"
    # Telegraf runs non-root and needs the group of the Docker socket (host specific).
    echo "DOCKER_SOCK_GID=$(stat -c %g /var/run/docker.sock 2>/dev/null || echo 999)"
    echo "ALERT_EMAIL_FROM=alerts@lab.internal"
    echo "ALERT_EMAIL_TO=admin@lab.internal"
  } >.env.ci.tmp
  mv -f .env.ci.tmp .env
  ./scripts/monitoring-render.sh
fi

# Spec 005: logs defaults in the CI .env (plain assignments, no secrets), then the random store
# password (git-ignored Docker secret) and DOCKER_GID.
if [ -x scripts/logs-bootstrap.sh ]; then
  {
    if [ -f .env ]; then
      grep -vE '^(LOGS_USER|LOGS_RETENTION|LOGS_MAX_DISK|LOGS_NET_SUBNET)=' .env || true
    fi
    echo "LOGS_USER=lab"
    echo "LOGS_RETENTION=7d"
    echo "LOGS_MAX_DISK=1GiB"
    echo "LOGS_NET_SUBNET=172.31.58.0/24"
  } >.env.ci.tmp
  mv -f .env.ci.tmp .env
  ./scripts/logs-bootstrap.sh
fi

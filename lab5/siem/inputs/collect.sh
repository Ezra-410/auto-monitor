#!/usr/bin/env bash
# Lab 5 M5 - collect raw identity telemetry from every source into RAW dir (then normalize.py indexes it).
set -uo pipefail
RAW=${1:-/tmp/conote-siem-raw}; rm -rf "$RAW"; mkdir -p "$RAW/synthetic"
K() { kubectl --context kind-conote-zt "$@"; }
kcx() { docker exec conote-keycloak /opt/keycloak/bin/kcadm.sh "$@" --config /tmp/kcadm.config; }
docker exec conote-keycloak sh -c '/opt/keycloak/bin/kcadm.sh config credentials --config /tmp/kcadm.config --server http://localhost:8180 --realm master --user "$KC_BOOTSTRAP_ADMIN_USERNAME" --password "$KC_BOOTSTRAP_ADMIN_PASSWORD"' >/dev/null 2>&1
K logs -n conote-security deploy/pam-controller -c pam-controller > "$RAW/pam.log" 2>/dev/null
K logs -n conote-security vault-0 -c vault > "$RAW/vault.log" 2>/dev/null
K logs -n conote-gateway deploy/api-gateway -c app   > "$RAW/app-api-gateway.log" 2>/dev/null
for d in documents admin notifications reporting; do K logs -n conote-app deploy/$d -c app > "$RAW/app-$d.log" 2>/dev/null; done
K logs -n conote-data deploy/database-backup -c app > "$RAW/app-database-backup.log" 2>/dev/null
kcx get events -r conote --max 5000 > "$RAW/keycloak-events.json" 2>/dev/null || echo '[]' > "$RAW/keycloak-events.json"
kcx get admin-events -r conote --max 5000 > "$RAW/keycloak-admin-events.json" 2>/dev/null || echo '[]' > "$RAW/keycloak-admin-events.json"
K logs -n spire spire-server-0 -c spire-server > "$RAW/spire.log" 2>/dev/null || true
python3 "$(dirname "$0")/../../simulations/events/make-synthetic.py" "$RAW/synthetic" >/dev/null
cp "$RAW"/synthetic/*.jsonl "$(dirname "$0")/../../simulations/events/" 2>/dev/null
echo "collected:"; wc -l "$RAW"/*.log "$RAW"/synthetic/*.jsonl 2>/dev/null | sed 's#'"$RAW"'/##'
echo "keycloak events: $(jq length "$RAW/keycloak-events.json")  admin events: $(jq length "$RAW/keycloak-admin-events.json")"

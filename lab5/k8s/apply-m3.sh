#!/usr/bin/env bash
# Lab 5 M3 - service accounts, workloads, data-zone rules, Vault secrets + dynamic DB creds.
# Usage (repo root): bash lab5/k8s/apply-m3.sh
set -euo pipefail
K() { kubectl --context kind-conote-zt "$@"; }
echo "[1/5] network + identity rules for the data zone";  K apply -f lab5/k8s/data-zone-lab5.yaml
echo "[2/5] Vault config (policies, k8s roles, KV, database engine)"
VX() { K exec -i -n conote-security vault-0 -c vault -- sh -c 'VAULT_TOKEN="$VAULT_DEV_ROOT_TOKEN_ID" vault "$@"' vault "$@"; }
for f in lab5/vault/policies/*-service.hcl; do VX policy write "$(basename "$f" .hcl)" - < "$f" >/dev/null; done
bash lab5/vault/bootstrap.sh
echo "[3/5] vault-client ConfigMap in conote-app + conote-data"
for ns in conote-app conote-data; do
  K -n $ns create configmap vault-client --from-file=vault-client.mjs=lab5/apps/vault-client.mjs --dry-run=client -o yaml | K apply -f -
done
echo "[4/5] workloads notifications, reporting, database-backup"
K apply -f lab5/k8s/lab5-services.yaml
for d in conote-app/notifications conote-app/reporting conote-data/database-backup; do
  K -n ${d%/*} rollout status deploy/${d#*/} --timeout=240s; done
echo "[5/5] service accounts per zone"
for ns in conote-gateway conote-app conote-data conote-security; do
  echo "[$ns] $(K get sa -n $ns --no-headers | awk '$1!="default"{printf $1" "}')"; done

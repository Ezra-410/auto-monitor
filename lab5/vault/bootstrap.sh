#!/usr/bin/env bash
# Re-runnable Vault configuration for Lab 5 (dev mode is in-memory: run again after any vault-0 restart)
# Usage (from repo root): bash lab5/vault/bootstrap.sh
set -euo pipefail
VX()  { kubectl --context kind-conote-zt exec -i -n conote-security vault-0 -- \
        sh -c 'VAULT_TOKEN="$VAULT_DEV_ROOT_TOKEN_ID" vault "$@"' vault "$@"; }
HERE=$(cd "$(dirname "$0")" && pwd)

echo "[audit]";    VX audit list 2>/dev/null | grep -q '^file/' || VX audit enable file file_path=stdout

echo "[policies]"
for f in "$HERE"/policies/*.hcl; do n=$(basename "$f" .hcl); VX policy write "$n" - < "$f" >/dev/null && echo "  policy $n"; done

echo "[jit token role]  allowed: pam-sysadmin, pam-dba, pam-secadmin | non-renewable | hard cap 30m"
VX write auth/token/roles/jit \
   allowed_policies="pam-sysadmin,pam-dba,pam-secadmin" \
   disallowed_policies="root" \
   orphan=true renewable=false \
   token_explicit_max_ttl=30m token_type=service >/dev/null

echo "[kubernetes auth]  (Vault validates pod service-account JWTs with the TokenReview API)"
VX auth list | grep -q '^kubernetes/' || VX auth enable kubernetes >/dev/null
VX write auth/kubernetes/config kubernetes_host="https://kubernetes.default.svc:443" >/dev/null
VX write auth/kubernetes/role/pam-controller \
   bound_service_account_names=pam-controller \
   bound_service_account_namespaces=conote-security \
   policies=pam-controller ttl=1h >/dev/null && echo "  role pam-controller"

echo "[lab secrets - disposable values]"
VX kv put secret/conote/admin/ops    note="lab-only admin runbook secret" >/dev/null
VX kv put secret/conote/dba/runbook  note="lab-only dba runbook secret"   >/dev/null
VX kv put secret/conote/dev/config   feature_flags="beta=on"              >/dev/null
echo "bootstrap OK"

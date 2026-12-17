#!/usr/bin/env bash
# Re-runnable Vault configuration for Lab 5 (dev mode is in-memory: run again after any vault-0 restart)
# Usage (from repo root): bash lab5/vault/bootstrap.sh
set -euo pipefail
VX()  { kubectl --context kind-conote-zt exec -i -n conote-security vault-0 -c vault -- \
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

echo "[M3 service identities: one Kubernetes-auth role per service account]"
k8s_role() { VX write "auth/kubernetes/role/$1" bound_service_account_names="$2" \
   bound_service_account_namespaces="$3" policies="$4" ttl=15m >/dev/null && echo "  role $1 -> sa $3/$2 -> policy $4"; }
k8s_role documents       documents       conote-app     documents-service
k8s_role notifications   notifications   conote-app     notifications-service
k8s_role reporting       reporting       conote-app     reporting-service
k8s_role database-backup database-backup conote-data   backup-service
k8s_role api-gateway     api-gateway     conote-gateway api-gateway-service

echo "[M3 per-service KV secrets - disposable lab values]"
VX kv put secret/conote/documents     db_username="documents_user" db_password="temporary-lab-password" >/dev/null
VX kv put secret/conote/notifications smtp_token="lab-only-smtp-token"   >/dev/null
VX kv put secret/conote/api-gateway   rate_limit_key="lab-only-gw-key"   >/dev/null
echo "  secret/conote/{documents,notifications,api-gateway}"

echo "[M3 database secrets engine -> dynamic, short-lived PostgreSQL users]"
VX secrets list | grep -q '^database/' || VX secrets enable database >/dev/null
PGU=$(kubectl --context kind-conote-zt -n conote-data get secret db-credentials -o jsonpath='{.data.POSTGRES_USER}' | base64 -d)
kubectl --context kind-conote-zt -n conote-data get secret db-credentials -o jsonpath='{.data.POSTGRES_PASSWORD}' | base64 -d \
 | VX write database/config/conote plugin_name=postgresql-database-plugin \
     connection_url="postgresql://{{username}}:{{password}}@db.conote-data.svc.cluster.local:5432/conote?sslmode=disable" \
     username="$PGU" password=- \
     allowed_roles="documents-rw,reporting-ro,backup,dba" verify_connection=false >/dev/null && echo "  connection conote (superuser password passed via stdin, never printed)"
db_role() { VX write "database/roles/$1" db_name=conote creation_statements=- default_ttl="$2" max_ttl="$3" < "$HERE/roles/$1.sql" >/dev/null \
   && echo "  db role $1 (ttl $2, max $3)"; }
db_role documents-rw 15m 1h
db_role reporting-ro 10m 30m
db_role backup       10m 30m
db_role dba          15m 15m
echo "bootstrap OK"

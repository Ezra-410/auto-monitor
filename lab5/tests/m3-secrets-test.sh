#!/usr/bin/env bash
# Lab 5 M3 evidence: per-service access, least privilege, rotation, revocation. No secret values printed.
set -uo pipefail
K() { kubectl --context kind-conote-zt "$@"; }
VX() { K exec -i -n conote-security vault-0 -c vault -- sh -c 'VAULT_TOKEN="$VAULT_DEV_ROOT_TOKEN_ID" vault "$@"' vault "$@"; }
J='{timestamp:.timestamp[11:19], src:.source, ev:.event_type, res:(.resource // .operation // .vault_role // "-"), out:.outcome, http, user:(.db_user // null), keys, ttl:(.lease_duration_s // .token_ttl_s // null)}'
line(){ printf '\n==== %s\n' "$*"; }

line "S1 Vault inventory: policies, Kubernetes roles, database roles"
VX policy list | tr '\n' ' '; echo
VX list auth/kubernetes/role | tail -n +3 | tr '\n' ' '; echo
VX list database/roles | tail -n +3 | tr '\n' ' '; echo

line "S2 documents (sa/documents) - own secret OK, dynamic DB user OK, notifications secret DENIED"
K exec -i -n conote-app deploy/documents -c app -- env SERVICE_NAME=documents VAULT_ROLE=documents POD_NAMESPACE=conote-app \
  SECRET_PATHS=secret/data/conote/documents FORBIDDEN_PATHS=secret/data/conote/notifications DB_ROLE=documents-rw ONCE=1 \
  node --input-type=module < lab5/apps/vault-client.mjs | jq -c "$J"

line "S3 notifications (sa/notifications) - own secret OK, documents secret DENIED (handout 5.4)"
K logs -n conote-app deploy/notifications -c app --tail 3 | jq -c "$J"

line "S4 reporting (sa/reporting) - read-only DB user: SELECT OK, INSERT DENIED"
K logs -n conote-app deploy/reporting -c app --tail 5 | jq -c "$J"

line "S5 database-backup (sa/database-backup) - backup DB user OK, admin secret DENIED"
K logs -n conote-data deploy/database-backup -c app --tail 4 | jq -c "$J"

line "S6 api-gateway (sa/api-gateway) - own secret OK, documents secret DENIED"
K exec -i -n conote-gateway deploy/api-gateway -c app -- env SERVICE_NAME=api-gateway VAULT_ROLE=api-gateway POD_NAMESPACE=conote-gateway \
  SECRET_PATHS=secret/data/conote/api-gateway FORBIDDEN_PATHS=secret/data/conote/documents ONCE=1 \
  node --input-type=module < lab5/apps/vault-client.mjs | jq -c "$J"

line "S7 KV rotation: new version of secret/conote/documents, obsolete version destroyed"
VX kv put secret/conote/documents db_username="documents_user" db_password="rotated-$(date +%s)" >/dev/null
VX kv metadata get -format=json secret/conote/documents | jq -c '{current_version:.data.current_version, versions:(.data.versions|map_values({created:.created_time[0:19], destroyed}))}'
VX kv destroy -versions=1 secret/conote/documents >/dev/null
VX kv metadata get -format=json secret/conote/documents | jq -c '{current_version:.data.current_version, versions:(.data.versions|map_values({destroyed}))}'
echo "read v1 after destroy:"; VX kv get -version=1 secret/conote/documents 2>&1 | grep -iE 'destroyed|No value' | head -2

line "S8 dynamic credential lifecycle: create -> works -> revoke lease -> rejected"
C=$(VX read -format=json database/creds/documents-rw)
U=$(jq -r .data.username <<<"$C"); P=$(jq -r .data.password <<<"$C"); L=$(jq -r .lease_id <<<"$C")
echo "issued user=$U lease_ttl=$(jq -r .lease_duration <<<"$C")s lease=$L"
try_login(){ printf '%s' "$P" | K exec -i -n conote-data deploy/db -c postgres -- sh -c \
  'read -r PGPASSWORD; export PGPASSWORD; psql -h 127.0.0.1 -U "$0" -d conote -tAc "select current_user" 2>&1 | tail -1' "$U"; }
echo "login before revoke: $(try_login)"
VX lease revoke "$L" >/dev/null && echo "lease revoked"
echo "login after  revoke: $(try_login)"
unset C P

line "S9 PostgreSQL: Vault-created users currently existing (short-lived, one per lease)"
K exec -n conote-data deploy/db -c postgres -- psql -U conote -d conote -tAc \
  "select rolname, rolvaliduntil from pg_roles where rolname like 'v-%' order by rolvaliduntil desc limit 8"

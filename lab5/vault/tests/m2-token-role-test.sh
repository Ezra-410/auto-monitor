#!/usr/bin/env bash
# Proves the Vault side of JIT: short-lived, capped, scoped, revocable tokens. Prints accessors only.
set -uo pipefail
VX() { kubectl --context kind-conote-zt exec -i -n conote-security vault-0 -- \
       sh -c 'VAULT_TOKEN="$VAULT_DEV_ROOT_TOKEN_ID" vault "$@"' vault "$@"; }
line(){ printf '\n---- %s\n' "$*"; }

line "T-a  JIT token for pam-dba, 15m (normal grant)"
A=$(VX token create -role=jit -policy=pam-dba -ttl=15m -explicit-max-ttl=15m -field=token_accessor)
echo "accessor=$A"
VX token lookup -accessor "$A" | grep -E '^(policies|ttl|explicit_max_ttl|renewable|orphan|role) '

line "T-b  ask for 'root' through the jit role  (expect: ERROR, not allowed)"
VX token create -role=jit -policy=root -ttl=5m -field=token_accessor 2>&1 | tail -2

line "T-c  ask for 120m  (expect: Vault caps explicit_max_ttl at the role's 30m)"
B=$(VX token create -role=jit -policy=pam-sysadmin -ttl=120m -explicit-max-ttl=120m -field=token_accessor 2>/dev/null)
VX token lookup -accessor "$B" | grep -E '^(ttl|explicit_max_ttl) '

line "T-d  try to renew a JIT token  (expect: not renewable)"
echo "renewable flag:"; VX token lookup -accessor "$B" | grep -E '^renewable '

line "T-e  revoke by accessor, then look it up  (expect: ERROR invalid accessor)"
VX token revoke -accessor "$A" && echo "revoked $A"
VX token lookup -accessor "$A" 2>&1 | tail -2
VX token revoke -accessor "$B" >/dev/null 2>&1

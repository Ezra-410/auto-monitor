# Lab 5 PAM test helpers.   Usage:  source lab5/pam/tests/lib.sh
# Never prints passwords, Keycloak tokens or Vault tokens.
KC_TOKEN_URL=https://keycloak.conote.local:8543/realms/conote/protocol/openid-connect/token
PAM_URL=${PAM_URL:-http://127.0.0.1:8090}
VAULT_URL=${VAULT_URL:-http://127.0.0.1:8200}

# start port-forwards (pam-controller :8090, vault :8200) if not running
pf_start() {
  pgrep -f "port-forward -n conote-security svc/pam-controller" >/dev/null || \
    (kubectl --context kind-conote-zt port-forward -n conote-security svc/pam-controller 8090:8080 >/tmp/pf-pam.log 2>&1 &)
  pgrep -f "port-forward -n conote-security svc/vault " >/dev/null || \
    (kubectl --context kind-conote-zt port-forward -n conote-security svc/vault 8200:8200 >/tmp/pf-vault.log 2>&1 &)
  sleep 2; curl -s "$PAM_URL/healthz" && echo "  <- pam-controller reachable on $PAM_URL"
}

# safe JWT summary (no signature, no token)
claims() {
  local p; p=$(printf '%s' "$1" | cut -d. -f2 | tr '_-' '/+')
  while [ $(( ${#p} % 4 )) -ne 0 ]; do p="$p="; done
  printf '%s' "$p" | base64 -d 2>/dev/null | jq -c '{user:.preferred_username, aud, amr:(.amr // []),
    roles:[(.realm_access.roles // [])[] | select(test("^(conote|pam)-"))], expires:(.exp|todate)}'
}

# direct-grant token (password only, or password+OTP) via lab client conote-lab4-cli
#   TOK_ADMIN01=$(get_token admin01)        TOK_STUDENT02=$(get_token student02 otp)
get_token() {
  local u=$1 pw otp extra=()
  read -rsp "password for $u: " pw; echo >&2
  if [ "${2:-}" = otp ]; then read -rp "current OTP code for $u: " otp; extra=(-d "totp=$otp"); fi
  printf '%s' "$pw" | curl -sk "$KC_TOKEN_URL" -d client_id=conote-lab4-cli -d grant_type=password \
      -d "username=$u" --data-urlencode "password@-" "${extra[@]}" \
    | jq -r '.access_token // ("ERROR: " + (.error_description // .error))' | tr -d '\r\n'
}

# take a token from the Windows clipboard (Postman browser login => amr contains otp/hwk)
#   copy the access token in Postman LAST, then TYPE:  grab TOK_STUDENT01
grab() {
  local t; t=$(powershell.exe -NoProfile -Command Get-Clipboard 2>/dev/null | tr -d '\r\n ')
  case "$t" in
    ey*.*.*) printf -v "$1" '%s' "$t"; echo "$1 captured:"; claims "$t" ;;
    *) echo "clipboard does not hold a JWT - copy the access token last, then type the command" ;;
  esac
}

# call the PAM controller; vault_token is always redacted on screen, raw body kept in PAM_LAST
#   pam "$TOK" POST /requests '{"target":{...}}'
pam() {
  local tok=$1 method=$2 path=$3 body=${4:-} out code
  if [ -n "$body" ]; then
    out=$(curl -s -X "$method" "$PAM_URL$path" -H "Authorization: Bearer $tok" -H 'content-type: application/json' -d "$body" -w '\n%{http_code}')
  else
    out=$(curl -s -X "$method" "$PAM_URL$path" -H "Authorization: Bearer $tok" -w '\n%{http_code}')
  fi
  code=$(printf '%s' "$out" | tail -n1); PAM_LAST=$(printf '%s' "$out" | sed '$d')
  printf '%s' "$PAM_LAST" | jq -c 'if type=="object" and has("vault_token") then .vault_token="***redacted***" else . end' 2>/dev/null || printf '%s\n' "$PAM_LAST"
  echo "[HTTP $code]"
}

# keep the JIT Vault token from the last activate response in $JIT_TOKEN (not printed)
jit_save() { JIT_TOKEN=$(printf '%s' "$PAM_LAST" | jq -r '.vault_token // empty'); [ -n "$JIT_TOKEN" ] && echo "JIT token stored (hidden)" || echo "no vault_token in last response"; }

# use the JIT token against Vault:  vread secret/data/conote/admin/ops
vread() {
  local code; code=$(curl -s -o /tmp/vread.json -w '%{http_code}' -H "X-Vault-Token: ${JIT_TOKEN:-none}" "$VAULT_URL/v1/$1")
  echo "GET $1 -> HTTP $code"; jq -c '.data.data // .errors' /tmp/vread.json 2>/dev/null; rm -f /tmp/vread.json
}

# JIT token metadata (ttl/policies) without printing it
vself() { curl -s -H "X-Vault-Token: ${JIT_TOKEN:-none}" "$VAULT_URL/v1/auth/token/lookup-self" \
  | jq -c '{policies:.data.policies, ttl_seconds:.data.ttl, explicit_max_ttl:.data.explicit_max_ttl, renewable:.data.renewable, meta:.data.meta, errors}'; }

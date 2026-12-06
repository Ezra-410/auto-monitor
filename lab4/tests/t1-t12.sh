#!/usr/bin/env bash
# Lab 4 M5 - full validation T1..T12 with ALL layers active:
#   OPA PDP (Rego) | PEPs (gateway, documents, admin) | NetworkPolicies (Calico) | STRICT mTLS + Istio AuthZ
# Writes a Markdown results table to docs/lab4/evidence/L4-M5-results.md
# Needs: export TOKEN_ALICE (student01) TOKEN_BOB (teacher02); TOKEN_ADMIN (student01 + MFA) optional.
# Never prints tokens.
set -u
: "${TOKEN_ALICE:?export TOKEN_ALICE (student01) first}"
: "${TOKEN_BOB:?export TOKEN_BOB (teacher02) first}"
cd ~/projects/auto-monitor
K="kubectl --context kind-conote-zt"
GW=http://127.0.0.1:8088
DOCS_H=documents.conote-app.svc.cluster.local
ADM_H=admin.conote-app.svc.cluster.local
DB_H=db.conote-data.svc.cluster.local
OUT=docs/lab4/evidence/L4-M5-results.md
ROWS=()

RAWTCP='timeout 4 bash -c "exec 3<>/dev/tcp/$0/$1" 2>/dev/null; rc=$?; if [ $rc -eq 0 ]; then echo OPEN; elif [ $rc -eq 124 ]; then echo "BLOCKED(timeout)"; else echo "BLOCKED(rc=$rc)"; fi'
PROBE='const net=require("net");const [h,p]=process.argv[1].split(":");
const s=net.connect({host:h,port:+p,timeout:4000});
s.on("connect",()=>{console.log("OPEN");s.destroy()});
s.on("timeout",()=>{console.log("BLOCKED(timeout)");s.destroy()});
s.on("error",e=>{console.log("BLOCKED("+e.code+")")});'

restore_opa() {
  if [ "$($K -n conote-app get deploy opa -o jsonpath='{.spec.replicas}' 2>/dev/null)" = "0" ]; then
    echo "!! restoring OPA to 2 replicas"; $K -n conote-app scale deploy/opa --replicas=2 >/dev/null
  fi
}
trap restore_opa EXIT

rec() {  # id layer scenario expected-pattern observed
  local st=KO; [[ "$5" == $4 ]] && st=OK
  printf '>> %-5s %-9s %-58s expected: %-18s observed: %-28s [%s]\n' "$1" "$2" "$3" "$4" "$5" "$st"
  ROWS+=("| $1 | $2 | $3 | \`$4\` | \`$5\` | **$st** |")
}
code() { curl -s -o /tmp/m5.body -w '%{http_code}' "$@"; }
idof() { python3 -c 'import json;print(json.load(open("/tmp/m5.body")).get("id",""))' 2>/dev/null; }
raw_from() { $K -n "$1" exec "deploy/$2" -c istio-proxy -- bash -c "$RAWTCP" "$3" "$4" 2>/dev/null | tail -1; }
attacker() {
  $K -n "$1" run "atk-$RANDOM" --rm -i --restart=Never --quiet \
     --labels=app=attacker,sidecar.istio.io/inject=false \
     --image=conote-lab4:0.2 --image-pull-policy=IfNotPresent --pod-running-timeout=2m \
     --command -- node -e "$PROBE" "$2" 2>/dev/null | grep -E 'OPEN|BLOCKED' | tail -1
}
executed() {  # since-time pattern doc-id -> count of EXECUTED lines for that doc
  $K -n conote-app logs deploy/documents -c app --since-time="$1" | grep "$2" | grep -c "$3"
}

echo "# Lab 4 M5 - validation T1..T12  ($(date -Is))"

echo; echo "## Setup: warm-up + one note per user (through the gateway)"
for i in 1 2; do code -H "Authorization: Bearer $TOKEN_ALICE" "$GW/documents/doc-warmup" >/dev/null; done
c=$(code -X POST -H "Authorization: Bearer $TOKEN_ALICE" -H 'Content-Type: application/json' -d '{"title":"M5 alice","body":"v1"}' "$GW/documents"); DOC_A=$(idof)
c2=$(code -X POST -H "Authorization: Bearer $TOKEN_BOB" -H 'Content-Type: application/json' -d '{"title":"M5 bob","body":"v1"}' "$GW/documents"); DOC_B=$(idof)
echo "DOC_A=$DOC_A (student01, HTTP $c)   DOC_B=$DOC_B (teacher02, HTTP $c2)"
[ -n "$DOC_A" ] && [ -n "$DOC_B" ] || { echo "STOP: setup failed (tokens expired?)"; exit 1; }

echo; echo "## T1-T4  OPA (PDP) decisions - queried directly (port-forward, bypasses the PEPs)"
$K -n conote-app port-forward svc/opa 18181:8181 >/tmp/pf-m5.log 2>&1 & PF=$!; sleep 4
opa() { curl -s localhost:18181/v1/data/conote/authz/allow -d "$1" \
        | python3 -c 'import sys,json;r=json.load(sys.stdin).get("result");print("true" if r is True else "false" if r is False else "none")'; }
U='{"id":"student01","role":"user","authenticated":true}'
rec T1 OPA "owner updates own document"            true  "$(opa "{\"input\":{\"user\":$U,\"action\":\"update\",\"resource\":{\"type\":\"document\",\"owner\":\"student01\"}}}")"
rec T2 OPA "user updates someone else's document"  false "$(opa "{\"input\":{\"user\":$U,\"action\":\"update\",\"resource\":{\"type\":\"document\",\"owner\":\"teacher02\"}}}")"
rec T3 OPA "admin without MFA on admin operation"  false "$(opa '{"input":{"user":{"id":"student01","role":"admin","authenticated":true},"action":"list_users","resource":{"type":"admin"},"context":{"mfa":false}}}')"
rec T4 OPA "input without user / without role"     false "$(opa '{"input":{"user":{"id":"student01","authenticated":true},"action":"read","resource":{"type":"document","owner":"student01"}}}')"
kill $PF 2>/dev/null

echo; echo "## T5  PEP - DENY through the gateway never reaches the operation"
M=$(date -u +%Y-%m-%dT%H:%M:%SZ)
c=$(code -X PUT -H "Authorization: Bearer $TOKEN_ALICE" -H 'Content-Type: application/json' -d '{"body":"T5 HACK"}' "$GW/documents/$DOC_B")
sleep 2; n=$(executed "$M" 'UPDATE EXECUTED' "$DOC_B")
rec T5 PEP "alice updates bob's note via gateway (403, log absent)" "403/exec=0" "$c/exec=$n"

echo; echo "## T6  PEP - fail-closed when OPA is down"
$K -n conote-app scale deploy/opa --replicas=0 >/dev/null
$K -n conote-app wait --for=delete pod -l app=opa --timeout=120s >/dev/null 2>&1
M=$(date -u +%Y-%m-%dT%H:%M:%SZ)
c=$(code -X PUT -H "Authorization: Bearer $TOKEN_ALICE" -H 'Content-Type: application/json' -d '{"body":"T6 must not run"}' "$GW/documents/$DOC_A")
sleep 2; n=$(executed "$M" 'UPDATE EXECUTED' "$DOC_A")
rec T6 PEP "OPA scaled to 0, owner updates own note (503, nothing run)" "503/exec=0" "$c/exec=$n"
$K -n conote-app scale deploy/opa --replicas=2 >/dev/null
$K -n conote-app rollout status deploy/opa --timeout=180s >/dev/null
sleep 5; for i in 1 2 3; do code -H "Authorization: Bearer $TOKEN_ALICE" "$GW/documents/$DOC_A" >/dev/null; done
c=$(code -H "Authorization: Bearer $TOKEN_ALICE" "$GW/documents/$DOC_A")
rec C1 control "after OPA restore, owner reads own note"  200 "$c"

echo; echo "## T7  bypass the gateway - direct call to the documents service"
rec T7 "PEP+Net" "attacker pod in app zone -> documents:8080 directly" "BLOCKED*" "$(attacker conote-app $DOCS_H:8080)"

echo; echo "## T8-T9  Network (L3/L4, raw TCP - Envoy bypassed)"
rec T8 Network "api-gateway -> db:5432"                    "BLOCKED*" "$(raw_from conote-gateway api-gateway $DB_H 5432)"
rec C2 control "documents -> db:5432 (allowed flow)"        OPEN       "$(raw_from conote-app documents $DB_H 5432)"
rec T9 Network "throwaway pod (default ns) -> db:5432"      "BLOCKED*" "$(attacker default $DB_H:5432)"

echo; echo "## T10-T11  mTLS + identity (runs lab4/tests/t10-t11.sh: temporary test-only hole, removed after)"
./lab4/tests/t10-t11.sh > /tmp/t1011.txt 2>&1
t10=$(grep -A3 '^## T10 - ' /tmp/t1011.txt | grep -o 'HTTP [0-9]*' | head -1 | cut -d' ' -f2)
t11=$(grep -A2 '^## T11 - ' /tmp/t1011.txt | grep -o 'HTTP [0-9]*' | head -1 | cut -d' ' -f2)
t11b=$(grep -A2 '^## T11 - ' /tmp/t1011.txt | grep -o 'RBAC: access denied' | head -1)
rec T10 mTLS "client WITHOUT certificate -> documents (reset)"         000 "$t10"
rec T11 mTLS "valid cert, unlisted identity sa/intruder -> documents" 403 "$t11"
echo "   T11 body: ${t11b:-?}"

echo; echo "## T12  Combined - a compromised pod in the app zone tries the database and admin"
a=$(raw_from conote-app documents $ADM_H 8080)
b=$(attacker conote-app $DB_H:5432)
c=$(attacker conote-app $ADM_H:8080)
echo "   a) compromised documents pod -> admin:8080 (lateral)       : $a"
echo "   b) attacker pod in app zone   -> db:5432                     : $b"
echo "   c) attacker pod in app zone   -> admin:8080                  : $c"
echo "   d) if the network were open (simulated in T10/T11): no cert -> reset; wrong identity -> 403 RBAC"
f=$($K -n conote-app exec deploy/documents -c app -- node -e \
 'fetch("http://opa.conote-app.svc.cluster.local:8181/v1/data/conote/authz/allow",{method:"POST",headers:{"content-type":"application/json"},body:JSON.stringify({input:{user:{id:"evil",role:"admin",authenticated:true},action:"list_users",resource:{type:"admin"},context:{mfa:true}}})}).then(r=>r.json()).then(j=>console.log(String(j.result))).catch(e=>console.log("ERR "+e.name))' 2>/dev/null | tail -1)
echo "   e) compromised documents pod forges an OPA query (role=admin, mfa=true) -> OPA says: $f   (see finding L4-F02)"
obs="a=${a%%(*} b=${b%%(*} c=${c%%(*}"
rec T12 Combined "compromised app-zone pod -> db and admin (blocked)" "a=BLOCKED b=BLOCKED c=BLOCKED" "$obs"

if [ -n "${TOKEN_ADMIN:-}" ]; then
  echo; echo "## C3  control - admin WITH MFA reaches the admin API"
  rec C3 control "student01 conote-admin + MFA (amr pwd,hwk) -> /admin/users" 200 "$(code -H "Authorization: Bearer $TOKEN_ADMIN" "$GW/admin/users")"
fi

{
  echo "# Lab 4 — Validation report T1–T12"
  echo
  echo "Run: $(date -Is) · cluster kind-conote-zt · OPA 1.23.0 · Calico · Istio 1.32.1 (STRICT) · services conote-lab4:0.3"
  echo
  echo "| ID | Layer | Scenario | Expected | Observed | Status |"
  echo "|---|---|---|---|---|---|"
  printf '%s\n' "${ROWS[@]}"
  echo
  echo "T12 detail: a) $a · b) $b · c) $c · e) forged OPA query from compromised documents → \`$f\`"
  echo
  echo "## Findings and corrective actions"
  echo
  echo "| ID | Finding | Action |"
  echo "|---|---|---|"
  echo "| L4-F01 | 502 returned to the client while documents still executed CREATE (gateway upstream timeout 3 s < PEP 2 s + DB) | **Fixed** (v0.3): gateway upstream timeout 6 s, PEP→OPA 2 s. Residual: idempotency key for POST |"
  echo "| L4-F02 | OPA trusts the input sent by a PEP: a compromised PEP (documents) can forge \`role=admin, mfa=true\` and get \`true\` (T12-e) | Contained here: admin is reachable only by the api-gateway identity (NetworkPolicy + Istio AuthZ). Improvement: PEPs send the raw JWT and OPA verifies it itself (\`io.jwt.decode_verify\` with the JWKS) |"
  echo "| L4-F03 | documents holds DB credentials that can read every note | Blast radius of a documents compromise. Improvement: per-service DB roles + Postgres row-level security on \`owner\` |"
  echo "| L4-F04 | Lab-only shortcuts: password-grant client \`conote-lab4-cli\`, temporary Keycloak admin \`kcadmin\`, JWKS copied into a ConfigMap | Disable \`conote-lab4-cli\` after the lab; create a permanent admin (Lab 2 M7); automate JWKS refresh or let OPA fetch it |"
} > "$OUT"
cat /tmp/t1011.txt >> docs/lab4/evidence/L4-M5-t10-t11-raw.txt

echo; echo "== Results table written to $OUT"
printf '%s\n' "${ROWS[@]}" | awk -F'|' '{print $2,$7}' | sort | uniq -c | awk '{print}' >/dev/null
echo "OK: $(printf '%s\n' "${ROWS[@]}" | grep -c '\*\*OK\*\*')   KO: $(printf '%s\n' "${ROWS[@]}" | grep -c '\*\*KO\*\*')"

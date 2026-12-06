#!/usr/bin/env bash
# Lab 4 end-to-end tests through the gateway (PEP #1) to documents/admin (PEP #2/#3).
# Needs exported TOKEN_ALICE (student01, no MFA), TOKEN_BOB (teacher02); TOKEN_ADMIN (student01 + MFA) optional.
# Never prints tokens.
set -u
GW=${GW:-http://127.0.0.1:8088}
K="kubectl --context kind-conote-zt"
BODY=/tmp/e2e.body

req() {  # label token method path [json]
  local label=$1 tok=$2 m=$3 p=$4 d=${5:-}
  local args=(-s -o "$BODY" -w '%{http_code}' -X "$m" "$GW$p")
  [ -n "$tok" ] && args+=(-H "Authorization: Bearer $tok")
  [ -n "$d" ]   && args+=(-H 'Content-Type: application/json' -d "$d")
  local code; code=$(curl "${args[@]}")
  printf '%-62s HTTP %s  %s\n' "$label" "$code" "$(head -c 120 "$BODY")"
}
id_from_body() { python3 -c 'import json,sys;print(json.load(open(sys.argv[1])).get("id",""))' "$BODY" 2>/dev/null; }

echo "# Lab 4 M2 end-to-end tests ($(date -Is))"
echo
echo "## Authentication (before any policy)"
req "No token                                  -> expect 401" ""            GET /documents/doc-x
req "Garbage token                             -> expect 401" "abc.def.ghi" GET /documents/doc-x

echo
echo "## Setup: each user creates one note"
req "alice (student01) creates a note          -> expect 201" "$TOKEN_ALICE" POST /documents '{"title":"alice note","body":"v1"}'
DOC_A=$(id_from_body)
req "bob (teacher02) creates a note            -> expect 201" "$TOKEN_BOB"   POST /documents '{"title":"bob note","body":"v1"}'
DOC_B=$(id_from_body)
echo "DOC_A=$DOC_A (owner student01)   DOC_B=$DOC_B (owner teacher02)"
[ -n "$DOC_A" ] && [ -n "$DOC_B" ] || { echo "STOP: note creation failed - fix this before T1/T2"; exit 1; }

echo
echo "## T1 - owner on own note"
req "T1 alice reads her note                   -> expect 200" "$TOKEN_ALICE" GET "/documents/$DOC_A"
req "T1 alice updates her note                 -> expect 200" "$TOKEN_ALICE" PUT "/documents/$DOC_A" '{"body":"v2 by owner"}'

echo
echo "## T2 / T5 - someone else's note (passes gateway, denied by documents PEP)"
req "T2 alice updates bob's note               -> expect 403" "$TOKEN_ALICE" PUT "/documents/$DOC_B" '{"body":"HACKED"}'
req "T2 alice deletes bob's note               -> expect 403" "$TOKEN_ALICE" DELETE "/documents/$DOC_B"
req "T2 bob reads alice's note                 -> expect 403" "$TOKEN_BOB"   GET "/documents/$DOC_A"
req "Unknown note                              -> expect 404" "$TOKEN_ALICE" GET "/documents/doc-doesnotexist"

echo
echo "## T3 - admin operations"
req "T3 student01 (conote-admin, NO MFA) list  -> expect 403" "$TOKEN_ALICE" GET /admin/users
req "   teacher02 (not admin) list users       -> expect 403" "$TOKEN_BOB"   GET /admin/users
if [ -n "${TOKEN_ADMIN:-}" ]; then
  req "   student01 (conote-admin + MFA) list    -> expect 200" "$TOKEN_ADMIN" GET /admin/users
  req "   student01 (conote-admin + MFA) audit   -> expect 200" "$TOKEN_ADMIN" GET /admin/audit
else
  echo "   (TOKEN_ADMIN not set: MFA admin tests skipped)"
fi

sleep 2
echo
echo "## T5 proof - a denied request never reaches the operation"
echo "-- documents: every EXECUTED line (bob's note $DOC_B must NOT appear in UPDATE/DELETE):"
$K -n conote-app logs deploy/documents --since=10m | grep 'EXECUTED' | grep -E "$DOC_A|$DOC_B"
echo "-- count of UPDATE/DELETE EXECUTED on $DOC_B (expect 0):"
$K -n conote-app logs deploy/documents --since=10m | grep -E 'UPDATE EXECUTED|DELETE EXECUTED' | grep -c "$DOC_B"
echo "-- documents PEP decisions on $DOC_B:"
$K -n conote-app logs deploy/documents --since=10m | grep pep_decision | grep "$DOC_B" \
  | python3 -c 'import sys,json;[print(d["user"],d["action"],"allow=",d["allow"],d["reasons"]) for d in map(json.loads,sys.stdin)]'
echo "-- gateway PEP decisions on admin routes:"
$K -n conote-gateway logs deploy/api-gateway --since=10m | grep pep_decision | grep '"type":"admin"' \
  | python3 -c 'import sys,json;[print(d["user"],d["action"],"mfa=",d["mfa"],"allow=",d["allow"],d["reasons"]) for d in map(json.loads,sys.stdin)]'

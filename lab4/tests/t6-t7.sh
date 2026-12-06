#!/usr/bin/env bash
# Lab 4 M2 - T6 (OPA down -> fail-closed 503, nothing executed)
#            T7 (gateway bypassed -> service PEP / signature check still decide)
# Needs: export TOKEN_ALICE (student01). Never prints tokens.
set -u
: "${TOKEN_ALICE:?export TOKEN_ALICE first}"
K="kubectl --context kind-conote-zt"
GW=http://127.0.0.1:8088
DOC_A=${DOC_A:-doc-54b5bfc9}      # owner student01 (from L4-M2-12)
DOC_B=${DOC_B:-doc-420afb5d}      # owner teacher02 (from L4-M2-12)
DOCS=http://documents.conote-app.svc.cluster.local:8080
RUN="$K -n conote-app run --rm -i --restart=Never --quiet --image=curlimages/curl:latest --image-pull-policy=IfNotPresent --pod-running-timeout=3m"

put_a() { curl -s -o /dev/null -w "  HTTP %{http_code}\n" -X PUT -H "Authorization: Bearer $TOKEN_ALICE" \
            -H 'Content-Type: application/json' -d "{\"body\":\"$1\"}" "$GW/documents/$DOC_A"; }

echo "# Lab 4 M2 - T6 / T7 ($(date -Is))   DOC_A=$DOC_A (student01)  DOC_B=$DOC_B (teacher02)"

echo; echo "## Baseline (OPA up): alice updates her own note -> expect 200"
put_a "baseline before T6"

echo; echo "## T6 - OPA scaled to 0 replicas"
$K -n conote-app scale deploy/opa --replicas=0
$K -n conote-app wait --for=delete pod -l app=opa --timeout=120s >/dev/null 2>&1
$K -n conote-app get deploy opa
MARK=$(date -u +%Y-%m-%dT%H:%M:%SZ)
echo "T6 alice updates her OWN note (normally allowed)   -> expect 503"; put_a "T6 must NOT execute"
echo "T6 alice reads her OWN note                        -> expect 503"
curl -s -o /dev/null -w "  HTTP %{http_code}\n" -H "Authorization: Bearer $TOKEN_ALICE" "$GW/documents/$DOC_A"
sleep 2
echo "-- gateway pep_error (fail-closed) lines:"
$K -n conote-gateway logs deploy/api-gateway --since-time="$MARK" | grep pep_error | cut -c1-200
echo "-- UPDATE EXECUTED while OPA was down (expect 0):"
$K -n conote-app logs deploy/documents --since-time="$MARK" | grep -c 'UPDATE EXECUTED'

echo; echo "## Restore OPA (2 replicas)"
$K -n conote-app scale deploy/opa --replicas=2
$K -n conote-app rollout status deploy/opa --timeout=180s
sleep 3
echo "After restore: alice updates her own note          -> expect 200"; put_a "after OPA restored"

echo; echo "## T7 - bypass the gateway: call documents DIRECTLY from a pod inside the cluster"
echo "T7a no token, direct GET bob's note                -> expect 401"
$RUN t7a -- -s -w "  HTTP %{http_code}\n" "$DOCS/documents/$DOC_B"

echo "T7b alice's real token, direct PUT on bob's note   -> expect 403 (documents PEP asks OPA)"
printf 'Authorization: Bearer %s\n' "$TOKEN_ALICE" | \
  $RUN t7b -- -s -w "  HTTP %{http_code}\n" -X PUT -H @- -H 'Content-Type: application/json' \
  -d '{"body":"HACKED via direct call"}' "$DOCS/documents/$DOC_B"

echo "T7c forged unsigned token (alg=none, claims teacher02) -> expect 401"
FORGED=$(python3 - <<'PY'
import base64, json, time
b = lambda d: base64.urlsafe_b64encode(json.dumps(d).encode()).rstrip(b"=").decode()
print(b({"alg": "none", "typ": "JWT"}) + "." + b({
  "iss": "https://keycloak.conote.local:8543/realms/conote", "aud": "conote-api",
  "preferred_username": "teacher02", "exp": int(time.time()) + 600,
  "realm_access": {"roles": ["conote-admin"]}, "amr": ["pwd", "hwk"]}) + ".")
PY
)
printf 'Authorization: Bearer %s\n' "$FORGED" | \
  $RUN t7c -- -s -w "  HTTP %{http_code}\n" -X PUT -H @- -H 'Content-Type: application/json' \
  -d '{"body":"HACKED with forged token"}' "$DOCS/documents/$DOC_B"

sleep 2
echo; echo "## T7 proof"
echo "-- UPDATE EXECUTED on bob's note $DOC_B in the last 10 min (expect 0):"
$K -n conote-app logs deploy/documents --since=10m | grep 'UPDATE EXECUTED' | grep -c "$DOC_B"
echo "-- documents PEP decisions on $DOC_B (direct calls):"
$K -n conote-app logs deploy/documents --since=5m | grep pep_decision | grep "$DOC_B" | cut -c1-230
echo "-- documents authentication failures (no token / forged):"
$K -n conote-app logs deploy/documents --since=5m | grep authn_failed | cut -c1-200

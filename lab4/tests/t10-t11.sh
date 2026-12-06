#!/usr/bin/env bash
# Lab 4 M4 - T10 (client without certificate -> refused by STRICT mTLS)
#            T11 (client with a valid mesh certificate but an unlisted identity -> 403 RBAC)
# To test the mTLS layer ON ITS OWN, a TEST-ONLY NetworkPolicy hole to documents:8080 is opened,
# then removed at the end. Everything created here carries the label purpose=lab4-T10-T11.
set -u
K="kubectl --context kind-conote-zt"
DOCS=http://documents.conote-app.svc.cluster.local:8080
GWURL=http://api-gateway.conote-gateway.svc.cluster.local:8080
IMG=curlimages/curl:latest

echo "# Lab 4 M4 - T10 / T11 ($(date -Is))"

echo; echo "## Setup (temporary): rogue namespace (no sidecar), intruder pod (sidecar, sa/intruder), test-only network hole"
$K -n rogue delete pod rogue --ignore-not-found >/dev/null 2>&1
$K -n conote-app delete pod intruder --ignore-not-found >/dev/null 2>&1
$K create ns rogue --dry-run=client -o yaml | $K apply -f -
$K label ns rogue zone=rogue istio-injection=disabled purpose=lab4-T10-T11 --overwrite
$K apply -f - <<'EOF'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: { name: test-only-mtls-hole, namespace: conote-app, labels: { purpose: lab4-T10-T11 } }
spec:
  podSelector: { matchLabels: { app: documents } }
  policyTypes: [Ingress]
  ingress:
  - from:
    - namespaceSelector: { matchLabels: { zone: rogue } }
    - podSelector: { matchLabels: { role: mtls-test } }
    ports: [{ protocol: TCP, port: 8080 }]
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: { name: test-only-intruder-egress, namespace: conote-app, labels: { purpose: lab4-T10-T11 } }
spec:
  podSelector: { matchLabels: { role: mtls-test } }
  policyTypes: [Egress]
  egress:
  - to: [{ podSelector: { matchLabels: { app: documents } } }]
    ports: [{ protocol: TCP, port: 8080 }]
EOF
$K -n conote-app create serviceaccount intruder --dry-run=client -o yaml | $K apply -f -
$K -n conote-app label sa intruder purpose=lab4-T10-T11 --overwrite >/dev/null
$K -n rogue run rogue --image=$IMG --restart=Never --labels=purpose=lab4-T10-T11 --command -- sleep 3600
$K -n conote-app run intruder --image=$IMG --restart=Never --labels=role=mtls-test,purpose=lab4-T10-T11 \
   --overrides='{"spec":{"serviceAccountName":"intruder"}}' --command -- sleep 3600
$K -n rogue wait --for=condition=Ready pod/rogue --timeout=180s
$K -n conote-app wait --for=condition=Ready pod/intruder --timeout=180s
$K -n rogue get pod rogue; $K -n conote-app get pod intruder
echo "-- intruder's mesh identity (it HAS a valid certificate):"
istioctl --context kind-conote-zt proxy-config secret intruder -n conote-app -o json \
  | python3 -c 'import sys,json,base64,subprocess
d=json.load(sys.stdin)
for s in d["dynamicActiveSecrets"]:
  if s["name"]=="default":
    pem=base64.b64decode(s["secret"]["tlsCertificate"]["certificateChain"]["inlineBytes"])
    print(subprocess.run(["openssl","x509","-noout","-ext","subjectAltName"],input=pem,capture_output=True).stdout.decode().strip())'

echo; echo "## T10 - client WITHOUT certificate (rogue, no sidecar) -> documents:8080   expect: connection reset, HTTP 000"
$K -n rogue exec rogue -- curl -sS -m 5 -o /dev/null -w 'HTTP %{http_code}\n' "$DOCS/health" 2>&1 | tail -2

echo; echo "## T10 control - same rogue pod -> public gateway port 8080 (PERMISSIVE exception)   expect: 200"
$K -n rogue exec rogue -- curl -s -m 5 -w '  HTTP %{http_code}\n' "$GWURL/health"

echo; echo "## T11 - client WITH valid cert but unlisted identity (sa/intruder) -> documents   expect: 403 RBAC: access denied"
$K -n conote-app exec intruder -c intruder -- curl -s -m 5 -w '  HTTP %{http_code}\n' "$DOCS/health"

echo; echo "## T11 control - allowed identity (sa/api-gateway) -> documents   expect: 200"
$K -n conote-gateway exec deploy/api-gateway -c app -- node -e \
  "fetch('$DOCS/health').then(async r=>console.log((await r.text())+'  HTTP '+r.status)).catch(e=>console.log('ERR',e.message))"

echo; echo "## Cleanup - remove everything labelled purpose=lab4-T10-T11"
$K -n conote-app delete networkpolicy -l purpose=lab4-T10-T11
$K -n conote-app delete pod intruder --wait=false
$K -n conote-app delete sa intruder
$K delete ns rogue --wait=false
echo "-- remaining test-only policies (expect none):"
$K get networkpolicy -A -l purpose=lab4-T10-T11

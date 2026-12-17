#!/usr/bin/env bash
# Lab 5 M4 - SPIRE deployment, registration, SVID validation. Usage (repo root): bash lab5/run-m4.sh
set -uo pipefail
K() { kubectl --context kind-conote-zt "$@"; }
S() { K exec -n spire spire-server-0 -c spire-server -- /opt/spire/bin/spire-server "$@"; }
REPO=https://spiffe.github.io/helm-charts-hardened/
line(){ printf '\n==== %s\n' "$*"; }
EV=docs/lab5/evidence; mkdir -p $EV
{
line "W1 install SPIRE (CRDs + server + agent + CSI driver + controller manager), trust domain conote.local"
helm upgrade --install --kube-context kind-conote-zt --create-namespace -n spire spire-crds /tmp/spire-charts/charts/spire-crds
helm upgrade --install --kube-context kind-conote-zt -n spire spire /tmp/spire-charts/charts/spire \
  -f lab5/spire/server/values.yaml --wait --timeout 15m
K label ns spire zone=security --overwrite >/dev/null
helm list -n spire --kube-context kind-conote-zt
K get pods -n spire -o wide
K get daemonset,statefulset -n spire -o yaml > lab5/spire/server/deployed-manifests.yaml

line "W2 server health + node attestation (agent identity proven with a projected SA token, k8s_psat)"
S healthcheck
S agent list

line "W3 trust bundle (CA certificate other services use to validate SVIDs)"
S bundle show -format spiffe 2>/dev/null | jq -c '{keys: [.keys[] | {use, kty, kid}], spiffe_refresh_hint, spiffe_sequence}' \
  || S bundle show | head -4
K get configmap -n spire spire-bundle -o jsonpath='{.metadata.name}{" -> distributed to agents\n"}' 2>/dev/null

line "W4 automatic registration (controller manager ClusterSPIFFEID: spiffe://conote.local/ns/<ns>/sa/<sa>)"
K get clusterspiffeids
S entry show | grep -E 'SPIFFE ID' | grep -E 'conote-(app|gateway|data|security)' | sort -u

line "W5 manual registration entries (handout 6.5)"
bash lab5/spire/registrations/manual-entries.sh

line "W6 SVID issuance: three probe pods in conote-app with different service accounts"
IMG=$(K get daemonset -n spire -o jsonpath='{.items[?(@.metadata.name=="spire-agent")].spec.template.spec.containers[0].image}')
echo "probe image = $IMG"
K delete pod -n conote-app -l purpose=lab5-svid-probe --ignore-not-found >/dev/null
sed "s#IMAGE#$IMG#" lab5/spire/tests/svid-probe.yaml | K apply -f -
K wait -n conote-app --for=condition=Ready pod -l purpose=lab5-svid-probe --timeout=180s >/dev/null; sleep 15
for p in svid-documents svid-notifications svid-impostor; do
  echo "--- $p (sa=$(K get pod $p -n conote-app -o jsonpath='{.spec.serviceAccountName}'))"
  K logs -n conote-app $p | grep -E 'SPIFFE ID|Valid until|Received' | sort -u | head -8
done

line "W7 impostor check: did the default-SA pod obtain a documents identity?  (expect NO)"
if K logs -n conote-app svid-impostor | grep -q 'sa/documents\|conote-app/documents'; then echo "FAIL: impostor got documents identity"; else echo "PASS: impostor did NOT get any documents SVID"; fi

line "W8 revocation: delete the manual documents entry -> that identity is no longer issued"
EID=$(S entry show -spiffeID spiffe://conote.local/workload/conote-app/documents | awk -F': ' '/Entry ID/ {print $2; exit}')
echo "deleting entry $EID"; S entry delete -entryID "$EID"
sleep 20
S entry show -spiffeID spiffe://conote.local/workload/conote-app/documents 2>&1 | tail -1
echo "probe view after deletion (last update):"
K logs -n conote-app svid-documents --tail 30 | grep -E 'Received|SPIFFE ID' | tail -3

line "W9 SPIRE server log lines (attestation / SVID signing) for the SIEM"
K logs -n spire spire-server-0 -c spire-server --tail 400 | grep -iE 'attest|Signed|X509-SVID|entry' | tail -8 | cut -c1-220
} 2>&1 | tee $EV/L5-M4-spire.txt

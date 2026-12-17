#!/usr/bin/env bash
# Lab 5 M3.1 tests: who can reach Vault?  Prints HTTP codes only.
set -uo pipefail
K() { kubectl --context kind-conote-zt "$@"; }
URL=http://vault.conote-security.svc.cluster.local:8200/v1/sys/health
JS="fetch('$URL',{signal:AbortSignal.timeout(4000)}).then(r=>console.log('HTTP',r.status)).catch(e=>console.log('BLOCKED',e.cause?.code||e.name))"
line(){ printf '\n---- %s\n' "$*"; }

line "Z1 pods in conote-security have sidecars (expect 2/2)"
K get pods -n conote-security

line "Z2 PAM controller -> Vault login through mTLS (expect pam_vault_login success)"
K logs -n conote-security deploy/pam-controller -c pam-controller | grep pam_vault_login | tail -1 | cut -c1-200

line "Z3 documents (allowed identity + allowed network) -> Vault  (expect HTTP 200)"
K exec -n conote-app deploy/documents -c app -- node -e "$JS"

line "Z4 admin (no Vault rule in the network policy) -> Vault  (expect HTTP 503 upstream error or BLOCKED: the network policy drops it)"
K exec -n conote-app deploy/admin -c app -- node -e "$JS"

line "Z5 impostor: pod LABELLED app=notifications but running as SA 'default' (expect HTTP 403 RBAC)"
K -n conote-app run z5-impostor --image=curlimages/curl --labels=app=notifications,purpose=lab5-test \
  --restart=Never --command -- sleep 300 >/dev/null
K -n conote-app wait --for=condition=Ready pod/z5-impostor --timeout=180s >/dev/null
K -n conote-app exec z5-impostor -c z5-impostor -- curl -s -m 5 -o /dev/null -w 'HTTP %{http_code}\n' "$URL"
K -n conote-app exec z5-impostor -c z5-impostor -- curl -s -m 5 "$URL"; echo
K -n conote-app delete pod z5-impostor --wait=false >/dev/null

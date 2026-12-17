#!/usr/bin/env bash
# Handout 6.5 style manual registration (in addition to the controller-manager automatic entries).
# Parent = the real node-attested SPIRE agent ID of this cluster (looked up, not guessed).
set -euo pipefail
S() { kubectl --context kind-conote-zt exec -n spire spire-server-0 -c spire-server -- /opt/spire/bin/spire-server "$@"; }
PARENT=$(S agent list | awk -F': ' '/SPIFFE ID/ {print $2; exit}')
echo "agent (parent) = $PARENT"
for sa in documents notifications reporting; do
  S entry create -parentID "$PARENT" -spiffeID "spiffe://conote.local/workload/conote-app/$sa" \
    -selector k8s:ns:conote-app -selector "k8s:sa:$sa" -x509SVIDTTL 600 2>&1 | grep -E 'Entry ID|SPIFFE ID|already' || true
done

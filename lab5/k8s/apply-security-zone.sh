#!/usr/bin/env bash
# Lab 5 M3.1 - put conote-security into the mesh + network/identity policies.
# Usage (repo root): bash lab5/k8s/apply-security-zone.sh
set -euo pipefail
K() { kubectl --context kind-conote-zt "$@"; }

echo "[1/6] conote-security joins the Istio mesh (sidecar injection)"
K label ns conote-security istio-injection=enabled --overwrite

echo "[2/6] PAM controller waits for its sidecar before starting"
K -n conote-security patch deploy pam-controller --type merge -p \
  '{"spec":{"template":{"metadata":{"annotations":{"proxy.istio.io/config":"{\"holdApplicationUntilProxyStarts\": true}"}}}}}'

echo "[3/6] network + identity policies"
K apply -f lab5/k8s/security-zone.yaml

echo "[4/6] Vault -> kube-apiserver egress (TokenReview), endpoint detected from the cluster"
read -r API_IP API_PORT < <(K get endpoints kubernetes -n default -o jsonpath='{.subsets[0].addresses[0].ip} {.subsets[0].ports[0].port}')
echo "      kube-apiserver endpoint = $API_IP:$API_PORT"
cat <<YAML | K apply -f -
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: { name: vault-egress-apiserver, namespace: conote-security }
spec:
  podSelector: { matchLabels: { app.kubernetes.io/name: vault } }
  policyTypes: [Egress]
  egress:
  - to: [{ ipBlock: { cidr: "$API_IP/32" } }]
    ports: [{ protocol: TCP, port: $API_PORT }]
YAML
K get networkpolicy vault-egress-apiserver -n conote-security -o yaml > lab5/k8s/generated-vault-egress-apiserver.yaml

echo "[5/6] restart vault-0 + pam-controller so they get sidecars (dev Vault is wiped -> bootstrap)"
K -n conote-security delete pod vault-0 --wait=true
K -n conote-security wait --for=condition=Ready pod/vault-0 --timeout=300s
bash lab5/vault/bootstrap.sh
K -n conote-security rollout restart deploy/pam-controller
K -n conote-security rollout status deploy/pam-controller --timeout=180s

echo "[6/6] state"
K get pods -n conote-security
K get networkpolicy -n conote-security
K get authorizationpolicy -n conote-security

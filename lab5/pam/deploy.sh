#!/usr/bin/env bash
# Build + deploy the PAM/JIT controller.  Usage (repo root): bash lab5/pam/deploy.sh
set -euo pipefail
K() { kubectl --context kind-conote-zt "$@"; }
IMG=conote-lab5-pam:0.1
KC_CERTS=https://keycloak.conote.local:8543/realms/conote/protocol/openid-connect/certs

echo "[1/5] build image $IMG"
docker build -q -t "$IMG" lab5/pam/controller
echo "[2/5] load image into kind cluster conote-zt"
kind load docker-image "$IMG" --name conote-zt
echo "[3/5] Keycloak public keys (JWKS) -> ConfigMap keycloak-jwks (public keys only)"
curl -sk "$KC_CERTS" -o /tmp/conote-jwks.json
jq -e '.keys | length > 0' /tmp/conote-jwks.json >/dev/null || { echo "JWKS download failed - is Keycloak up?"; exit 1; }
K -n conote-security create configmap keycloak-jwks --from-file=jwks.json=/tmp/conote-jwks.json --dry-run=client -o yaml | K apply -f -
echo "[4/5] JIT policy -> ConfigMap jit-policy"
K -n conote-security create configmap jit-policy --from-file=jit-policy.json=lab5/pam/policies/jit-policy.json --dry-run=client -o yaml | K apply -f -
echo "[5/5] apply manifest + restart"
K apply -f lab5/k8s/pam-controller.yaml
K -n conote-security rollout restart deploy/pam-controller
K -n conote-security rollout status deploy/pam-controller --timeout=180s

#!/usr/bin/env bash
# One-shot M3 (3.1 security zone + 3.2/3.3 secrets). Usage (repo root): bash lab5/run-m3.sh
set -uo pipefail
mkdir -p docs/lab5/evidence
bash lab5/k8s/apply-security-zone.sh 2>&1 | tee docs/lab5/evidence/L5-M3-1-apply.txt
bash lab5/tests/m3-1-zone-test.sh    2>&1 | tee docs/lab5/evidence/L5-M3-1-zone-test.txt
bash lab5/k8s/apply-m3.sh            2>&1 | tee docs/lab5/evidence/L5-M3-apply.txt
echo "waiting 20s for the new services' first Vault cycle..."; sleep 20
bash lab5/tests/m3-secrets-test.sh   2>&1 | tee docs/lab5/evidence/L5-M3-secrets-test.txt
grep -c 'hvs\.' docs/lab5/evidence/L5-M3-*.txt

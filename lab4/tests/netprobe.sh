#!/usr/bin/env bash
# Lab 4 - network reachability probe (L3/L4 only), mesh-aware version.
# - From a service pod: runs in the istio-proxy container (uid 1337), whose traffic BYPASSES Envoy,
#   so the result is the raw NetworkPolicy decision (a connection through Envoy would always look open).
# - From an "attacker" pod: throwaway pod WITHOUT sidecar (label sidecar.istio.io/inject=false).
# Note: a TCP connect only tests the network wall; mTLS and RBAC are tested by T10/T11.
set -u
K="kubectl --context kind-conote-zt"
IMG=conote-lab4:0.2
RAWTCP='timeout 4 bash -c "exec 3<>/dev/tcp/$0/$1" 2>/dev/null; rc=$?; if [ $rc -eq 0 ]; then echo OPEN; elif [ $rc -eq 124 ]; then echo "BLOCKED(timeout)"; else echo "BLOCKED(rc=$rc)"; fi'
PROBE='const net=require("net");const [h,p]=process.argv[1].split(":");
const s=net.connect({host:h,port:+p,timeout:4000});
s.on("connect",()=>{console.log("OPEN");s.destroy()});
s.on("timeout",()=>{console.log("BLOCKED(timeout)");s.destroy()});
s.on("error",e=>{console.log("BLOCKED("+e.code+")")});'

GW_H=api-gateway.conote-gateway.svc.cluster.local
DOCS_H=documents.conote-app.svc.cluster.local
ADM_H=admin.conote-app.svc.cluster.local
OPA_H=opa.conote-app.svc.cluster.local
DB_H=db.conote-data.svc.cluster.local

from_deploy() { $K -n "$1" exec "deploy/$2" -c istio-proxy -- bash -c "$RAWTCP" "$3" "$4" 2>/dev/null | tail -1; }
from_pod() {
  $K -n "$1" run "probe-$RANDOM" --rm -i --restart=Never --quiet \
     --labels=app=probe,sidecar.istio.io/inject=false \
     --image=$IMG --image-pull-policy=IfNotPresent --pod-running-timeout=2m \
     --command -- node -e "$PROBE" "$2" 2>/dev/null | grep -E 'OPEN|BLOCKED' | tail -1
}
row() { printf '%-4s %-48s %-20s %-8s\n' "$1" "$2" "$3" "$4"; }

echo "# Lab 4 network probe (L3/L4, mesh-aware) - $(date -Is)   ${1:-}"
printf '%-4s %-48s %-20s %-8s\n' "ID" "FROM -> TO" "RESULT" "EXPECTED"
row N1  "api-gateway -> documents:8080"            "$(from_deploy conote-gateway api-gateway $DOCS_H 8080)" OPEN
row N2  "api-gateway -> admin:8080"                "$(from_deploy conote-gateway api-gateway $ADM_H 8080)"  OPEN
row N3  "api-gateway -> opa:8181"                  "$(from_deploy conote-gateway api-gateway $OPA_H 8181)"  OPEN
row N4  "api-gateway -> db:5432              (T8)" "$(from_deploy conote-gateway api-gateway $DB_H 5432)"   BLOCKED
row N5  "documents -> opa:8181"                    "$(from_deploy conote-app documents $OPA_H 8181)"        OPEN
row N6  "documents -> db:5432"                     "$(from_deploy conote-app documents $DB_H 5432)"         OPEN
row N7  "admin -> opa:8181"                        "$(from_deploy conote-app admin $OPA_H 8181)"            OPEN
row N8  "admin -> db:5432"                         "$(from_deploy conote-app admin $DB_H 5432)"             OPEN
row N9  "documents -> admin:8080       (lateral)"  "$(from_deploy conote-app documents $ADM_H 8080)"        BLOCKED
row N10 "documents -> api-gateway:8080 (reverse)"  "$(from_deploy conote-app documents $GW_H 8080)"         BLOCKED
row N11 "attacker pod in conote-app -> db    (T9)" "$(from_pod conote-app $DB_H:5432)"                      BLOCKED
row N12 "attacker pod in conote-app -> documents"  "$(from_pod conote-app $DOCS_H:8080)"                    BLOCKED
row N13 "attacker pod in conote-app -> opa"        "$(from_pod conote-app $OPA_H:8181)"                     BLOCKED
row N14 "attacker pod in default ns -> db"         "$(from_pod default $DB_H:5432)"                         BLOCKED
row N15 "attacker pod in default ns -> documents"  "$(from_pod default $DOCS_H:8080)"                       BLOCKED
row N16 "attacker pod in default ns -> api-gateway" "$(from_pod default $GW_H:8080)"                        OPEN

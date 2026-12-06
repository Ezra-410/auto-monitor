#!/usr/bin/env bash
# Lab 4 M3 - network reachability probe (L3/L4). Run BEFORE and AFTER NetworkPolicies.
# Opens a TCP connection (3 s timeout) from a real service pod (kubectl exec) or from a
# throwaway "attacker" pod (kubectl run), and prints OPEN / BLOCKED next to the expected
# result once the micro-segmentation is applied.
set -u
K="kubectl --context kind-conote-zt"
IMG=conote-lab4:0.2           # already in the cluster, has node
PROBE='const net=require("net");const [h,p]=process.argv[1].split(":");
const s=net.connect({host:h,port:+p,timeout:3000});
s.on("connect",()=>{console.log("OPEN");s.destroy()});
s.on("timeout",()=>{console.log("BLOCKED(timeout)");s.destroy()});
s.on("error",e=>{console.log("BLOCKED("+e.code+")")});'

GW=api-gateway.conote-gateway.svc.cluster.local:8080
DOCS=documents.conote-app.svc.cluster.local:8080
ADM=admin.conote-app.svc.cluster.local:8080
OPA=opa.conote-app.svc.cluster.local:8181
DB=db.conote-data.svc.cluster.local:5432

from_deploy() {  # ns deploy target
  $K -n "$1" exec "deploy/$2" -c app -- node -e "$PROBE" "$3" 2>/dev/null | tail -1
}
from_pod() {     # ns target   (throwaway attacker pod, label app=probe)
  $K -n "$1" run "probe-$RANDOM" --rm -i --restart=Never --quiet --labels=app=probe \
     --image=$IMG --image-pull-policy=IfNotPresent --pod-running-timeout=2m \
     --command -- node -e "$PROBE" "$2" 2>/dev/null | grep -E 'OPEN|BLOCKED' | tail -1
}
row() { printf '%-4s %-44s %-24s %-8s\n' "$1" "$2" "$3" "$4"; }

echo "# Lab 4 M3 network probe - $(date -Is)   ${1:-}"
printf '%-4s %-44s %-24s %-8s\n' "ID" "FROM -> TO" "RESULT" "EXPECTED(after M3)"
row N1  "api-gateway -> documents:8080"            "$(from_deploy conote-gateway api-gateway $DOCS)" OPEN
row N2  "api-gateway -> admin:8080"                "$(from_deploy conote-gateway api-gateway $ADM)"  OPEN
row N3  "api-gateway -> opa:8181"                  "$(from_deploy conote-gateway api-gateway $OPA)"  OPEN
row N4  "api-gateway -> db:5432            (T8)"   "$(from_deploy conote-gateway api-gateway $DB)"   BLOCKED
row N5  "documents -> opa:8181"                    "$(from_deploy conote-app documents $OPA)"        OPEN
row N6  "documents -> db:5432"                     "$(from_deploy conote-app documents $DB)"         OPEN
row N7  "admin -> opa:8181"                        "$(from_deploy conote-app admin $OPA)"            OPEN
row N8  "admin -> db:5432"                         "$(from_deploy conote-app admin $DB)"             OPEN
row N9  "documents -> admin:8080   (lateral)"      "$(from_deploy conote-app documents $ADM)"        BLOCKED
row N10 "documents -> api-gateway:8080 (reverse)"  "$(from_deploy conote-app documents $GW)"         BLOCKED
row N11 "attacker pod in conote-app -> db   (T9)"  "$(from_pod conote-app $DB)"                      BLOCKED
row N12 "attacker pod in conote-app -> documents"  "$(from_pod conote-app $DOCS)"                    BLOCKED
row N13 "attacker pod in conote-app -> opa"        "$(from_pod conote-app $OPA)"                     BLOCKED
row N14 "attacker pod in default ns -> db"         "$(from_pod default $DB)"                         BLOCKED
row N15 "attacker pod in default ns -> documents"  "$(from_pod default $DOCS)"                       BLOCKED
row N16 "attacker pod in default ns -> api-gateway (public entry)" "$(from_pod default $GW)"         OPEN

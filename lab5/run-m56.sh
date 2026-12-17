#!/usr/bin/env bash
# Lab 5 M5 + M6 in one go: SIEM up -> attacks -> collect -> normalize -> detect -> dashboard -> incident report.
# Usage (repo root): bash lab5/run-m56.sh
set -uo pipefail
EV=docs/lab5/evidence; mkdir -p $EV
echo "==== M5.1 SIEM: Elasticsearch + Kibana (docker, localhost only)"
docker compose -f lab5/siem/docker-compose.yml up -d
for i in $(seq 1 60); do curl -s 127.0.0.1:9200/_cluster/health >/dev/null && break; sleep 5; done
curl -s '127.0.0.1:9200/_cluster/health' | jq -c '{cluster_name, status, number_of_nodes}' | tee $EV/L5-M5-siem-health.txt
curl -s 127.0.0.1:9200 | jq -c '{name, version: .version.number, tagline}' | tee -a $EV/L5-M5-siem-health.txt

echo "==== M6 attack simulations"
bash lab5/simulations/scenarios/run-attacks.sh 2>&1 | tee $EV/L5-M6-attacks.txt

echo "==== M5.2 collect + normalize (common event schema)"
sleep 5
bash lab5/siem/inputs/collect.sh /tmp/conote-siem-raw 2>&1 | tee $EV/L5-M5-collect.txt
python3 lab5/siem/inputs/normalize.py /tmp/conote-siem-raw 2>&1 | tee -a $EV/L5-M5-collect.txt
echo "sample normalized event:" | tee -a $EV/L5-M5-collect.txt
curl -s '127.0.0.1:9200/conote-identity-events/_search?size=1&q=event_type:pam_request_denied' | jq '.hits.hits[0]._source | del(.original)' | tee -a $EV/L5-M5-collect.txt

echo "==== M5.3 detection rules -> alerts"
python3 lab5/siem/alerts/engine.py rules 2>&1 | tee $EV/L5-M5-alerts.txt
echo "==== M5.4 identity security dashboard"
python3 lab5/siem/alerts/engine.py dashboard 2>&1 | tee $EV/L5-M5-dashboard.txt
echo "==== M6 incident investigation report"
python3 lab5/siem/alerts/engine.py report docs/lab5/incident-report.md
curl -s '127.0.0.1:9200/conote-alerts/_search?size=50' | jq '[.hits.hits[]._source | {rule_id, severity, entity, match_count, sources}]' > lab5/siem/alerts/alerts-export.json

echo "==== Kibana data views (open http://localhost:5601 when ready)"
for i in $(seq 1 40); do curl -s 127.0.0.1:5601/api/status | grep -q '"level":"available"' && break; sleep 5; done
for v in "conote-identity-events*:Co-Note identity events" "conote-alerts*:Co-Note identity alerts"; do
  curl -s -X POST 127.0.0.1:5601/api/data_views/data_view -H 'kbn-xsrf: true' -H 'Content-Type: application/json' \
   -d "{\"data_view\":{\"title\":\"${v%%:*}\",\"name\":\"${v#*:}\",\"timeFieldName\":\"timestamp\"}}" | jq -c '{created: .data_view.title, error: .message}'
done
grep -c 'hvs\.' $EV/L5-M5-*.txt $EV/L5-M6-*.txt

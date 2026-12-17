#!/usr/bin/env python3
"""Generates the synthetic identity-lab events (handout 8.2: Golden/Silver Ticket use controlled
synthetic telemetry; no real Kerberos is forged). Timestamps = now, so detection windows apply."""
import json, os, sys, uuid
from datetime import datetime, timedelta, timezone
out = sys.argv[1]; os.makedirs(out, exist_ok=True)
now = datetime.now(timezone.utc)
t = lambda s: (now - timedelta(seconds=s)).isoformat()
def w(name, rows):
    with open(os.path.join(out, name), 'w') as f:
        for r in rows: r.setdefault('event_id', str(uuid.uuid4())); f.write(json.dumps(r) + '\n')
# A1 Golden Ticket: normal TGTs (10h lifetime, AES) vs forged-looking TGT (10 years, RC4, no AS-REQ seen)
w('a1-golden-ticket.jsonl', [
  *[{'timestamp': t(600 - i * 60), 'event_type': 'kerberos_tgt_issued', 'scenario': 'A1', 'identity': {'id': u, 'type': 'human'},
     'ticket_type': 'TGT', 'source': 'identity-lab', 'ticket_lifetime_hours': 10, 'encryption': 'aes256-cts', 'outcome': 'success',
     'severity': 'info', 'source_ip': '10.0.0.21'} for i, u in enumerate(['student01', 'teacher01', 'support01', 'teacher02'])],
  {'timestamp': t(120), 'event_type': 'kerberos_ticket_anomaly', 'scenario': 'A1', 'identity': {'id': 'administrator', 'type': 'human'},
   'ticket_type': 'TGT', 'source': 'identity-lab', 'anomaly': 'unexpected_ticket_lifetime', 'ticket_lifetime_hours': 87600,
   'encryption': 'rc4-hmac', 'preceding_as_req': False, 'outcome': 'suspicious', 'severity': 'critical', 'source_ip': '10.0.0.66'}])
# A2 Silver Ticket: service ticket for documents presented without a matching TGT, by a service identity in a user context
w('a2-silver-ticket.jsonl', [
  *[{'timestamp': t(500 - i * 60), 'event_type': 'kerberos_service_ticket_issued', 'scenario': 'A2', 'identity': {'id': 'student01', 'type': 'human'},
     'service': 'documents', 'source': 'identity-lab', 'outcome': 'success', 'severity': 'info', 'matching_tgt': True} for i in range(3)],
  {'timestamp': t(90), 'event_type': 'kerberos_service_ticket_anomaly', 'scenario': 'A2', 'identity': {'id': 'conote-service', 'type': 'service_account'},
   'service': 'documents', 'source': 'identity-lab', 'anomaly': 'unexpected_service_identity', 'matching_tgt': False,
   'pac_validated': False, 'outcome': 'suspicious', 'severity': 'high', 'source_ip': '10.0.0.66'}])
# A4 OAuth consent phishing (consent screen step; client really exists in Keycloak, see run-m6)
w('a4-oauth-consent.jsonl', [
  {'timestamp': t(60), 'event_type': 'oauth_consent_granted', 'scenario': 'A4', 'identity': {'id': 'testuser', 'type': 'human'},
   'application': 'untrusted-conote-client', 'requested_scopes': ['openid', 'profile', 'email', 'offline_access'],
   'risk': 'excessive_permissions', 'source': 'keycloak-consent-sim', 'outcome': 'granted', 'severity': 'high'}])
# SPIRE anomalies (DET-05 / DET-06) - complements the real impostor test of M4
w('spire-anomalies.jsonl', [
  {'timestamp': t(45), 'event_type': 'spire_attestation_failure', 'scenario': 'A5', 'identity': {'id': 'spiffe://conote.local/spire/agent/k8s_psat/conote/unknown-node', 'type': 'workload'},
   'source': 'spire-sim', 'anomaly': 'psat_audience_mismatch', 'outcome': 'failure', 'severity': 'high'},
  {'timestamp': t(30), 'event_type': 'workload_identity_misuse', 'scenario': 'A5', 'identity': {'id': 'spiffe://conote.local/ns/conote-app/sa/default', 'type': 'workload'},
   'resource': 'spiffe://conote.local/ns/conote-app/sa/documents', 'source': 'spire-sim', 'anomaly': 'requested_identity_of_other_service',
   'outcome': 'denied', 'severity': 'high'}])
print('synthetic events written to', out)

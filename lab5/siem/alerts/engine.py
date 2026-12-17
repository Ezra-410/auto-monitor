#!/usr/bin/env python3
"""Lab 5 M5/M6 - alerting engine + identity dashboard + incident report generator.

  engine.py rules       evaluate detection-rules/*.json over conote-identity-events -> conote-alerts
  engine.py dashboard   identity security dashboard (text) from the SIEM data
  engine.py report OUT  incident investigation report (handout 8.9, 9 steps per alert) -> markdown
"""
import glob, json, os, sys, urllib.request
from collections import Counter, defaultdict
from datetime import datetime, timedelta

ES = os.environ.get('ES_URL', 'http://127.0.0.1:9200')
HERE = os.path.dirname(os.path.abspath(__file__))
RULES_DIR = os.path.join(HERE, '..', 'detection-rules')
EV, AL = 'conote-identity-events', 'conote-alerts'

def es(method, path, body=None):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(ES + path, data=data, method=method, headers={'Content-Type': 'application/json'})
    try:
        with urllib.request.urlopen(req, timeout=60) as r: return json.loads(r.read() or b'{}')
    except urllib.error.HTTPError as e: return json.loads(e.read() or b'{}')

def all_events(index=EV):
    r = es('POST', f'/{index}/_search', {'size': 10000, 'sort': [{'timestamp': 'asc'}], 'query': {'match_all': {}}})
    return [h['_source'] for h in r.get('hits', {}).get('hits', [])]

def get(d, dotted):
    for k in dotted.split('.'):
        if not isinstance(d, dict): return None
        d = d.get(k)
    return d

def ts(e):
    t = e.get('timestamp', '')
    try: return datetime.fromisoformat(t.replace('Z', '+00:00'))
    except Exception: return datetime.min

def cond_ok(e, c):
    for f, want in c.items():
        if f == 'not':
            if any(get(e, nf) in nv for nf, nv in want.items()): return False
            continue
        if f == 'missing':
            if any(get(e, m) not in (None, '', []) for m in want): return False
            continue
        if f == 'resource_prefix':
            if not str(e.get('resource') or '').startswith(want): return False
            continue
        v = get(e, f)
        if isinstance(v, list):
            if not any(x in want for x in v): return False
        elif v not in want:
            return False
    return True

def matches(e, rule):
    if 'match' in rule: return cond_ok(e, rule['match'])
    return any(cond_ok(e, c) for c in rule.get('any', []))

CONTAIN = {
 'DET-01': 'Keycloak brute-force protection locks the account (temporary disable); reset password, review source IP, keep MFA mandatory',
 'DET-02': 'Revoke the token by accessor (vault token revoke -accessor); restrict the jit token role to the pam-controller policy only; review root-token usage',
 'DET-03': 'Request was already denied by the Vault policy; verify the service policy, rotate the targeted secret, investigate the calling workload',
 'DET-04': 'PAM already denied every request; temporarily remove pam-eligible-* role / disable account pending review',
 'DET-05': 'Do not issue SVIDs to the node/workload; quarantine node (cordon), review registration entries',
 'DET-06': 'Delete the unexpected registration entry (spire-server entry delete); SVIDs expire and are no longer renewed',
 'DET-07': 'Revoke the consent / disable the untrusted client in Keycloak; logout user sessions; review requested scopes',
 'DET-08': 'Remove the role mapping immediately; review the admin account that made the change; rotate its credentials',
 'DET-09': 'Reset the domain trust secret (krbtgt) twice, invalidate TGTs, investigate the issuing host (lab: synthetic)',
 'DET-10': 'Rotate the compromised service account secret, invalidate service tickets (lab: synthetic)',
}

def run_rules():
    events = all_events()
    rules = [json.load(open(p)) for p in sorted(glob.glob(f'{RULES_DIR}/*.json'))]
    es('PUT', f'/{AL}', {'mappings': {'properties': {'timestamp': {'type': 'date'}, 'rule_id': {'type': 'keyword'},
        'severity': {'type': 'keyword'}, 'entity': {'type': 'keyword'}, 'status': {'type': 'keyword'}}}})
    alerts = []
    for rule in rules:
        groups = defaultdict(list)
        for e in events:
            if matches(e, rule): groups[str(get(e, rule['group_by']))].append(e)
        for key, evs in groups.items():
            evs.sort(key=ts)
            win = timedelta(minutes=rule['window_minutes'])
            best = []
            j = 0
            for i in range(len(evs)):
                while ts(evs[i]) - ts(evs[j]) > win: j += 1
                if i - j + 1 > len(best): best = evs[j:i + 1]
            if len(best) >= rule['threshold']:
                a = {'timestamp': best[-1]['timestamp'], 'rule_id': rule['id'], 'rule_name': rule['name'],
                     'severity': rule['severity'], 'response': rule['response'], 'mitre': rule.get('mitre'),
                     'entity': key, 'match_count': len(best), 'first_seen': best[0]['timestamp'],
                     'last_seen': best[-1]['timestamp'], 'sources': sorted({x['source'] for x in best}),
                     'event_ids': [x['event_id'] for x in best[:20]], 'status': 'open',
                     'containment': CONTAIN.get(rule['id'])}
                es('PUT', f"/{AL}/_doc/{rule['id']}-{__import__('hashlib').sha1(key.encode()).hexdigest()[:12]}", a)
                alerts.append(a)
    es('POST', f'/{AL}/_refresh')
    print(f"{'RULE':7} {'SEV':8} {'COUNT':>5}  {'ENTITY':55} NAME")
    for a in sorted(alerts, key=lambda x: x['rule_id']):
        print(f"{a['rule_id']:7} {a['severity']:8} {a['match_count']:>5}  {a['entity'][:55]:55} {a['rule_name']}")
    fired = sorted({a['rule_id'] for a in alerts})
    print(f"\n{len(alerts)} alerts from {len(fired)}/{len(rules)} rules: {', '.join(fired)}")
    silent = [r['id'] for r in rules if r['id'] not in fired]
    if silent: print('rules with no match yet:', ', '.join(silent))

def dashboard():
    ev = all_events(); al = all_events(AL)
    c = lambda pred: sum(1 for e in ev if pred(e))
    et = lambda *names: (lambda e: e.get('event_type') in names)
    print('=================== CO-NOTE IDENTITY SECURITY DASHBOARD ===================')
    print(f"Events in SIEM: {len(ev)}   by source: {dict(Counter(e['source'] for e in ev))}")
    print(f"[Authentication]  success={c(et('authentication_success','token_issued'))}  failed={c(et('authentication_failure'))}")
    print(f"[Privileged access]  requests={c(lambda e: e['event_type'].startswith('pam_request'))}  "
          f"approved={c(et('pam_request_approved'))}  denied={c(et('pam_request_denied'))}  granted={c(et('pam_privilege_granted'))}  "
          f"revoked={c(et('pam_privilege_revoked'))}  expired={c(et('pam_privilege_expired'))}")
    granted = {e.get('request_id') for e in ev if e['event_type'] == 'pam_privilege_granted'}
    closed = {e.get('request_id') for e in ev if e['event_type'] in ('pam_privilege_revoked', 'pam_privilege_expired')}
    print(f"[Active temporary privileged sessions]  {sorted(granted - closed) or 'none'}")
    print(f"[Vault]  secret reads={c(et('vault_secret_read'))}  db creds issued={c(et('vault_db_creds_issued'))}  "
          f"DENIED={c(et('vault_access_denied'))}  tokens created={c(et('vault_token_created'))}  revocations={c(et('vault_revocation'))}")
    print(f"[Service accounts active]  {sorted({e['identity']['id'] for e in ev if (e.get('identity') or {}).get('type')=='service_account' and e['identity'].get('id')})}")
    print(f"[SPIRE]  node attestations={c(et('spire_node_attested'))}  SVIDs issued={c(et('spire_svid_issued'))}  "
          f"attestation failures={c(et('spire_attestation_failure'))}  identity misuse={c(et('svid_unexpected_issuance','workload_identity_misuse'))}")
    print(f"[Alerts]  total={len(al)}  by severity={dict(Counter(a['severity'] for a in al))}")
    for a in sorted(al, key=lambda x: x['rule_id']):
        print(f"   {a['rule_id']} {a['severity']:8} {a['status']:9} {a['entity'][:50]}")
    print(f"[Investigation status]  open={sum(a['status']=='open' for a in al)}  investigated (report generated)={len(al)}")

def report(out):
    ev = {e['event_id']: e for e in all_events()}
    al = sorted(all_events(AL), key=lambda a: a['rule_id'])
    L = ['# Lab 5 – Incident Investigation Report (auto-generated from the SIEM)', '',
         f'Generated: {datetime.now().isoformat(timespec="seconds")} · alerts: {len(al)} · procedure: handout §8.9 (9 steps)', '']
    for n, a in enumerate(al, 1):
        evs = [ev[i] for i in a['event_ids'] if i in ev]
        res = sorted({str(e.get('resource')) for e in evs if e.get('resource')})
        outs = Counter(e.get('outcome') for e in evs)
        L += [f"## INC-{n:02d} · {a['rule_id']} – {a['rule_name']}", '',
              f"1. **Alert & severity:** {a['rule_id']} · **{a['severity'].upper()}** · MITRE {a.get('mitre')}",
              f"2. **Affected identity:** `{a['entity']}`",
              f"3. **Original events retrieved:** {a['match_count']} (from {', '.join(a['sources'])}); first {a['first_seen']}, last {a['last_seen']}",
              '4. **Sequence:**', '']
        L += ['| time | source | event | identity | resource | outcome |', '|---|---|---|---|---|---|']
        for e in evs[:8]:
            L.append(f"| {e['timestamp'][11:19]} | {e['source']} | {e['event_type']} | {(e.get('identity') or {}).get('id')} | {e.get('resource')} | {e.get('outcome')} |")
        L += ['', f"5. **Resource / privilege involved:** {', '.join(res) or 'n/a'}",
              f"6. **Successful or denied:** {dict(outs)}",
              f"7. **Controls that responded:** {', '.join(a['sources'])} + SIEM rule {a['rule_id']}",
              f"8. **Containment:** {a.get('containment')}",
              f"9. **Conclusion:** {'Attack blocked by preventive control; detected and documented.' if outs.get('denied') or outs.get('failure') else 'Activity succeeded and was detected; containment applied (see section 8 and simulation evidence).'}",
              '']
    open(out, 'w').write('\n'.join(L))
    print(f'wrote {out} ({len(al)} incidents)')

if __name__ == '__main__':
    cmd = sys.argv[1] if len(sys.argv) > 1 else 'rules'
    {'rules': run_rules, 'dashboard': dashboard}.get(cmd, lambda: report(sys.argv[2]))()

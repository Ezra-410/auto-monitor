#!/usr/bin/env python3
"""Lab 5 M5 - normalize identity telemetry from every source into the common event schema
and bulk-index it into Elasticsearch (index conote-identity-events). Idempotent (_id = hash).

Sources (raw files written by collect.sh into RAW dir):
  pam.log                  PAM/JIT controller JSON events
  vault.log                Vault audit device (JSON request/response lines)
  app-*.log                Co-Note services (Lab 4 JSON + Lab 5 vault-client JSON)
  keycloak-events.json     Keycloak user events (LOGIN, LOGIN_ERROR, GRANT_CONSENT, ...)
  keycloak-admin-events.json  Keycloak admin events (role mappings, client changes)
  spire.log                SPIRE server log (logfmt)
  synthetic/*.jsonl        Synthetic scenario events (Golden/Silver ticket, OAuth consent, ...)
Never indexes secret values: Vault audit data is already HMAC-hashed; tokens are dropped.
"""
import glob, hashlib, json, os, re, sys, urllib.request
from datetime import datetime, timezone

RAW = sys.argv[1] if len(sys.argv) > 1 else '/tmp/conote-siem-raw'
ES = os.environ.get('ES_URL', 'http://127.0.0.1:9200')
INDEX = 'conote-identity-events'

def es(method, path, body=None, ndjson=False):
    data = None
    if body is not None:
        data = body.encode() if isinstance(body, str) else json.dumps(body).encode()
    req = urllib.request.Request(ES + path, data=data, method=method,
        headers={'Content-Type': 'application/x-ndjson' if ndjson else 'application/json'})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return r.status, json.loads(r.read() or b'{}')
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read() or b'{}')

def iso(v):
    if v is None: return datetime.now(timezone.utc).isoformat()
    if isinstance(v, (int, float)): return datetime.fromtimestamp(v / 1000, timezone.utc).isoformat()
    return str(v)

def ev(timestamp, event_type, source, identity_id=None, identity_type=None, role=None, outcome=None,
       severity='info', resource=None, source_ip=None, raw=None, raw_id=None, **extra):
    d = {'timestamp': iso(timestamp), 'event_type': event_type, 'source': source,
         'identity': {'id': identity_id, 'type': identity_type, 'role': role},
         'outcome': outcome, 'severity': severity, 'resource': resource, 'source_ip': source_ip,
         'raw_id': raw_id, 'original': raw}
    d.update({k: v for k, v in extra.items() if v is not None})
    d['event_id'] = hashlib.sha1(json.dumps([d['timestamp'], source, event_type, raw_id, json.dumps(raw, sort_keys=True, default=str)[:2000]]).encode()).hexdigest()
    return d

def lines(path):
    if not os.path.exists(path): return
    with open(path, errors='replace') as f:
        for ln in f:
            ln = ln.strip()
            if ln.startswith('{'):
                try: yield json.loads(ln)
                except json.JSONDecodeError: pass

out = []

# ---------------- PAM / JIT controller (already in the common schema)
for r in lines(f'{RAW}/pam.log'):
    idn = r.get('identity') or {}
    out.append(ev(r.get('timestamp'), r.get('event_type'), 'pam-jit', idn.get('id'), idn.get('type', 'human'),
        ','.join(idn.get('roles', []) or []) or None, r.get('outcome'), r.get('severity', 'info'),
        r.get('resource') or r.get('privileged_role'), r.get('source_ip'), r, r.get('event_id'),
        operation=r.get('operation'), reasons=r.get('reasons'), request_id=r.get('request_id'),
        approval_id=r.get('approval_id'), privileged_role=r.get('privileged_role'),
        approved_by=r.get('approved_by'), mfa=r.get('mfa')))

# ---------------- Vault audit device
for r in lines(f'{RAW}/vault.log'):
    if r.get('type') != 'response': continue
    req, auth, resp = r.get('request') or {}, r.get('auth') or {}, r.get('response') or {}
    path, err = req.get('path', ''), r.get('error') or ''
    meta = auth.get('metadata') or {}
    if meta.get('service_account_name'):
        who, wtype = f"system:serviceaccount:{meta.get('service_account_namespace')}:{meta.get('service_account_name')}", 'service_account'
    elif (auth.get('policies') or []) == ['root'] or 'root' in (auth.get('policies') or []):
        who, wtype = 'vault-root-token', 'privileged_token'
    elif auth.get('display_name', '').startswith('token-jit') or 'jit' in auth.get('display_name', ''):
        who, wtype = auth.get('display_name'), 'jit_token'
    else:
        who, wtype = auth.get('display_name') or None, 'token'
    if path == 'auth/kubernetes/login':
        rm = (resp.get('auth') or {}).get('metadata') or {}
        who = f"system:serviceaccount:{rm.get('service_account_namespace')}:{rm.get('service_account_name')}" if rm else who
        et, wtype = ('vault_login_failure' if err else 'vault_login'), 'service_account'
    elif path.startswith('auth/token/create'):
        et = 'vault_token_created'
    elif path.startswith('auth/token/revoke') or path.startswith('sys/leases/revoke'):
        et = 'vault_revocation'
    elif path.startswith('database/creds/'):
        et = 'vault_db_creds_issued'
    elif path.startswith('secret/'):
        et = 'vault_secret_read'
    elif path.startswith('sys/policies') or path.startswith('sys/policy'):
        et = 'vault_policy_access'
    else:
        continue  # health checks, lookups, mounts... not identity-relevant
    denied = 'permission denied' in err
    if denied: et = 'vault_access_denied'
    out.append(ev(r.get('time'), et, 'vault', who, wtype, ','.join(auth.get('policies') or []) or None,
        'denied' if denied else ('failure' if err else 'success'),
        'high' if denied else 'info', path, req.get('remote_address'),
        {'path': path, 'operation': req.get('operation'), 'error': err, 'display_name': auth.get('display_name'),
         'policies': auth.get('policies'), 'token_type': auth.get('token_type'),
         'request_id': req.get('id'), 'role_name': (req.get('data') or {}).get('role_name')},
        req.get('id'), operation=req.get('operation'),
        jit_role_used=('auth/token/create/jit' in path) or None))

# ---------------- Co-Note application services
for p in sorted(glob.glob(f'{RAW}/app-*.log')):
    svc = os.path.basename(p)[4:-4]
    for r in lines(p):
        if 'event_type' in r:      # Lab 5 vault-client
            idn = r.get('identity') or {}
            out.append(ev(r.get('timestamp'), r['event_type'], f'conote-{svc}', idn.get('id'), 'service_account', None,
                r.get('outcome'), r.get('severity', 'info'), r.get('resource') or r.get('operation'), None, r, None))
        elif r.get('event') == 'pep_decision':   # Lab 4 PEP
            allow = r.get('allow')
            out.append(ev(r.get('ts'), 'authorization_decision', f'conote-{svc}', r.get('user') or r.get('sub'), 'human',
                r.get('role'), 'success' if allow else 'denied', 'info' if allow else 'medium',
                r.get('path') or r.get('action'), None, r, None, reasons=r.get('reasons')))

# ---------------- Keycloak user events
kc = []
try: kc = json.load(open(f'{RAW}/keycloak-events.json'))
except Exception: pass
KMAP = {'LOGIN': ('authentication_success', 'success', 'info'), 'LOGIN_ERROR': ('authentication_failure', 'failure', 'medium'),
        'CODE_TO_TOKEN': ('token_issued', 'success', 'info'), 'GRANT_CONSENT': ('oauth_consent_granted', 'granted', 'high'),
        'REVOKE_GRANT': ('oauth_consent_revoked', 'success', 'info'), 'LOGOUT': ('logout', 'success', 'info'),
        'UPDATE_CREDENTIAL': ('credential_update', 'success', 'medium'), 'REMOVE_CREDENTIAL': ('credential_removed', 'success', 'medium')}
for r in kc:
    t = r.get('type', '')
    et, oc, sev = KMAP.get(t, (f'keycloak_{t.lower()}', 'failure' if t.endswith('_ERROR') else 'success', 'medium' if t.endswith('_ERROR') else 'info'))
    d = r.get('details') or {}
    out.append(ev(r.get('time'), et, 'keycloak', d.get('username') or r.get('userId'), 'human', None, oc, sev,
        r.get('clientId'), r.get('ipAddress'), r, r.get('id'), error=r.get('error'),
        grant_type=d.get('grant_type'), requested_scopes=d.get('scope', '').split() if d.get('scope') else None))

# ---------------- Keycloak admin events (role mappings = privilege changes)
try: kca = json.load(open(f'{RAW}/keycloak-admin-events.json'))
except Exception: kca = []
for r in kca:
    rt, op, rep = r.get('resourceType', ''), r.get('operationType', ''), r.get('representation') or ''
    roles = []
    try: roles = [x.get('name') for x in json.loads(rep)] if rep.startswith('[') else []
    except Exception: pass
    priv = any(x and (x == 'conote-admin' or x.startswith('pam-')) for x in roles)
    et = 'privilege_assignment' if (rt.endswith('ROLE_MAPPING') and op == 'CREATE') else \
         'privilege_removal' if (rt.endswith('ROLE_MAPPING') and op == 'DELETE') else f'keycloak_admin_{rt.lower()}_{op.lower()}'
    ad = r.get('authDetails') or {}
    out.append(ev(r.get('time'), et, 'keycloak-admin', ad.get('userId'), 'admin_console', None, 'success',
        'high' if (priv and op == 'CREATE') else 'low', r.get('resourcePath'), ad.get('ipAddress'),
        {'resourcePath': r.get('resourcePath'), 'operationType': op, 'resourceType': rt, 'roles': roles}, r.get('id'),
        roles_changed=roles or None, privileged_change=priv or None))

# ---------------- SPIRE server (logfmt)
KV = re.compile(r'(\w[\w_]*)=("([^"\\]|\\.)*"|\S+)')
for p in [f'{RAW}/spire.log']:
    if not os.path.exists(p): continue
    for ln in open(p, errors='replace'):
        f = {m.group(1): m.group(2).strip('"') for m in KV.finditer(ln)}
        msg = f.get('msg', '')
        if 'attestation' in msg.lower() or 'attest' in msg.lower():
            et = 'spire_attestation_failure' if f.get('level') in ('error', 'warning') else 'spire_node_attested'
        elif 'X509-SVID' in msg or 'Signed X509' in msg or 'svid' in msg.lower():
            et = 'spire_svid_issued'
        elif f.get('level') == 'error':
            et = 'spire_error'
        else:
            continue
        out.append(ev(f.get('time'), et, 'spire-server', f.get('spiffe_id') or f.get('agent_id') or f.get('caller_id'),
            'workload', None, 'failure' if 'failure' in et or 'error' in et else 'success',
            'high' if 'failure' in et else 'info', f.get('spiffe_id'), f.get('caller_addr'), f, None))

# ---------------- Synthetic scenario events (Golden/Silver ticket, OAuth consent, SPIRE anomalies)
for p in sorted(glob.glob(f'{RAW}/synthetic/*.jsonl')):
    for r in lines(p):
        idn = r.get('identity')
        idv = idn.get('id') if isinstance(idn, dict) else idn
        out.append(ev(r.get('timestamp'), r.get('event_type'), r.get('source', 'identity-lab'), idv,
            (idn.get('type') if isinstance(idn, dict) else None) or r.get('identity_type'), None,
            r.get('outcome'), r.get('severity', 'info'), r.get('service') or r.get('application') or r.get('resource'),
            r.get('source_ip'), r, r.get('event_id'), scenario=r.get('scenario'), anomaly=r.get('anomaly'),
            ticket_type=r.get('ticket_type'), requested_scopes=r.get('requested_scopes'), risk=r.get('risk'), synthetic=True))

# ---------------- index
SCHEMA = json.load(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'common-event-schema.json')))
es('PUT', f'/{INDEX}', {'mappings': SCHEMA['mappings']})
buf, n = [], 0
for d in out:
    buf.append(json.dumps({'index': {'_index': INDEX, '_id': d['event_id']}}))
    buf.append(json.dumps(d, default=str))
    if len(buf) >= 1000:
        es('POST', '/_bulk', '\n'.join(buf) + '\n', True); n += len(buf) // 2; buf = []
if buf: es('POST', '/_bulk', '\n'.join(buf) + '\n', True); n += len(buf) // 2
es('POST', f'/{INDEX}/_refresh')
from collections import Counter
c = Counter(d['source'] for d in out)
print(f'indexed {n} normalized events into {INDEX}:', dict(c))

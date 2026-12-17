// Lab 5 M3 - workload side of secrets management.
// A Co-Note service proves WHO it is to Vault with its own Kubernetes service-account token,
// reads ONLY its own secrets, gets short-lived dynamic DB credentials, and logs every step as JSON.
// Never logs secret values or passwords (keys / usernames / lease metadata only).
import { readFileSync } from 'node:fs';
import pg from 'pg';

const E = process.env;
const VAULT = E.VAULT_ADDR || 'http://vault.conote-security.svc.cluster.local:8200';
const SERVICE = E.SERVICE_NAME || 'unknown';
const ROLE = E.VAULT_ROLE || SERVICE;
const SECRETS = (E.SECRET_PATHS || '').split(',').filter(Boolean);
const FORBIDDEN = (E.FORBIDDEN_PATHS || '').split(',').filter(Boolean);
const DB_ROLE = E.DB_ROLE || '';
const DB_WRITE_TEST = E.DB_WRITE_TEST === '1';
const ONCE = E.ONCE === '1';
const EVERY = Number(E.INTERVAL_S || 120) * 1000;

const log = (o) => console.log(JSON.stringify({ timestamp: new Date().toISOString(), source: `conote-${SERVICE}`,
  identity: { id: `system:serviceaccount:${E.POD_NAMESPACE || '?'}:${ROLE}`, type: 'service_account' }, ...o }));

async function v(method, path, token, body) {
  const r = await fetch(`${VAULT}/v1/${path}`, { method, signal: AbortSignal.timeout(5000),
    headers: { 'content-type': 'application/json', ...(token ? { 'X-Vault-Token': token } : {}) },
    body: body ? JSON.stringify(body) : undefined });
  let j = {}; try { j = await r.json(); } catch { /* empty */ }
  return { status: r.status, j };
}

async function cycle() {
  const jwt = readFileSync('/var/run/secrets/kubernetes.io/serviceaccount/token', 'utf8').trim();
  const login = await v('POST', 'auth/kubernetes/login', null, { role: ROLE, jwt });
  if (login.status !== 200) {
    log({ event_type: 'vault_login', outcome: 'failure', severity: 'high', http: login.status, detail: (login.j.errors || []).join(';') });
    return;
  }
  const tok = login.j.auth.client_token;
  log({ event_type: 'vault_login', outcome: 'success', severity: 'info', vault_role: ROLE,
    policies: login.j.auth.token_policies, token_ttl_s: login.j.auth.lease_duration });

  for (const p of SECRETS) {
    const r = await v('GET', p, tok);
    log({ event_type: 'vault_secret_read', resource: p, outcome: r.status === 200 ? 'success' : 'denied',
      severity: r.status === 200 ? 'info' : 'high', http: r.status, keys: Object.keys(r.j?.data?.data || {}) });
  }
  for (const p of FORBIDDEN) {
    const r = await v('GET', p, tok);
    log({ event_type: 'vault_secret_read', resource: p, outcome: r.status === 200 ? 'success' : 'denied',
      expected: 'denied', severity: r.status === 200 ? 'critical' : 'medium', http: r.status,
      detail: (r.j.errors || []).join(';') });
  }
  if (DB_ROLE) {
    const c = await v('GET', `database/creds/${DB_ROLE}`, tok);
    if (c.status !== 200) { log({ event_type: 'vault_db_creds', resource: DB_ROLE, outcome: 'denied', severity: 'high', http: c.status }); }
    else {
      const { username, password } = c.j.data;
      log({ event_type: 'vault_db_creds', resource: `database/creds/${DB_ROLE}`, outcome: 'success', severity: 'info',
        db_user: username, lease_id: c.j.lease_id, lease_duration_s: c.j.lease_duration, renewable: c.j.renewable });
      const client = new pg.Client({ host: E.PGHOST || 'db.conote-data.svc.cluster.local', port: 5432,
        database: E.PGDATABASE || 'conote', user: username, password, connectionTimeoutMillis: 4000 });
      try {
        await client.connect();
        const q = await client.query('SELECT count(*)::int AS n FROM documents');
        log({ event_type: 'db_query', operation: 'SELECT documents', db_user: username, outcome: 'success', rows_counted: q.rows[0].n, severity: 'info' });
        if (DB_WRITE_TEST) {
          try {
            await client.query("INSERT INTO documents(id,owner,title) VALUES ('lab5-ro-test','reporting','x')");
            log({ event_type: 'db_query', operation: 'INSERT documents', db_user: username, outcome: 'success', expected: 'denied', severity: 'critical' });
          } catch (e) {
            log({ event_type: 'db_query', operation: 'INSERT documents', db_user: username, outcome: 'denied', expected: 'denied', severity: 'info', detail: e.message });
          }
        }
      } catch (e) {
        log({ event_type: 'db_query', db_user: username, outcome: 'failure', severity: 'medium', detail: e.message });
      } finally { await client.end().catch(() => {}); }
    }
  }
}

do {
  try { await cycle(); } catch (e) { log({ event_type: 'client_error', outcome: 'error', severity: 'medium', detail: String(e.message) }); }
  if (!ONCE) await new Promise((r) => setTimeout(r, EVERY));
} while (!ONCE);

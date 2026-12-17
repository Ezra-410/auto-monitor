// Co-Note Lab 5 - PAM / Just-in-Time access controller
// The "guard at the key cabinet": verifies the Keycloak identity, eligibility, MFA,
// target, duration and approval, then asks Vault for a short-lived, non-renewable token.
// Every decision is written to stdout as one JSON event (common event schema -> SIEM in M5).
import express from 'express';
import { createLocalJWKSet, jwtVerify } from 'jose';
import { readFileSync } from 'node:fs';
import { randomUUID } from 'node:crypto';

const CFG = {
  port: Number(process.env.PORT || 8080),
  issuer: process.env.OIDC_ISSUER,
  audience: process.env.OIDC_AUDIENCE || 'conote-api',
  jwksPath: process.env.JWKS_PATH || '/etc/conote/jwks.json',
  policyPath: process.env.POLICY_PATH || '/etc/pam/jit-policy.json',
  vaultAddr: process.env.VAULT_ADDR || 'http://vault.conote-security.svc.cluster.local:8200',
  vaultRole: process.env.VAULT_K8S_ROLE || 'pam-controller',
  saTokenPath: process.env.SA_TOKEN_PATH || '/var/run/secrets/kubernetes.io/serviceaccount/token',
  sweepMs: 15000,
};
if (!CFG.issuer) { console.error('OIDC_ISSUER is required'); process.exit(1); }

const POLICY = JSON.parse(readFileSync(CFG.policyPath, 'utf8'));
const JWKS = createLocalJWKSet(JSON.parse(readFileSync(CFG.jwksPath, 'utf8')));

// ------------------------------------------------------------------ logging (common event schema)
function log(ev) {
  console.log(JSON.stringify({
    timestamp: new Date().toISOString(),
    event_id: randomUUID(),
    source: 'pam-jit',
    ...ev,
  }));
}
const ident = (u) => ({ id: u.id, type: 'human', roles: u.roles.filter((r) => /^(conote|pam)-/.test(r)) });

// ------------------------------------------------------------------ authentication (Keycloak JWT)
async function authn(req, res, next) {
  const m = (req.get('authorization') || '').match(/^Bearer (\S+)$/);
  if (!m) {
    log({ event_type: 'pam_auth_failure', outcome: 'denied', severity: 'medium', reasons: ['missing_token'], source_ip: req.ip, path: req.path });
    return res.status(401).json({ error: 'missing_token' });
  }
  try {
    const { payload } = await jwtVerify(m[1], JWKS, { issuer: CFG.issuer, audience: CFG.audience });
    const roles = payload.realm_access?.roles || [];
    const amr = Array.isArray(payload.amr) ? payload.amr : [];
    req.user = { id: payload.preferred_username, roles, amr, mfa: amr.some((a) => POLICY.mfa_amr_values.includes(a)) };
    return next();
  } catch (e) {
    log({ event_type: 'pam_auth_failure', outcome: 'denied', severity: 'medium', reasons: ['invalid_token'], detail: e.code || e.name, source_ip: req.ip, path: req.path });
    return res.status(401).json({ error: 'invalid_token' });
  }
}

// ------------------------------------------------------------------ Vault client (Kubernetes auth)
let vaultTok = null;
let vaultTokExp = 0;
async function vaultLogin() {
  const jwt = readFileSync(CFG.saTokenPath, 'utf8').trim();
  const r = await vcall('/v1/auth/kubernetes/login', { role: CFG.vaultRole, jwt }, false);
  vaultTok = r.auth.client_token;
  vaultTokExp = Date.now() + Math.max(60, r.auth.lease_duration - 120) * 1000;
}
async function vcall(path, body, auth = true, retried = false) {
  if (auth && (!vaultTok || Date.now() > vaultTokExp)) await vaultLogin();
  const res = await fetch(CFG.vaultAddr + path, {
    method: 'POST',
    headers: { 'content-type': 'application/json', ...(auth ? { 'X-Vault-Token': vaultTok } : {}) },
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(5000),
  });
  const txt = await res.text();
  let j = {};
  try { j = txt ? JSON.parse(txt) : {}; } catch { /* non-JSON */ }
  if (res.status === 403 && auth && !retried) { vaultTok = null; return vcall(path, body, auth, true); } // Vault restarted?
  if (!res.ok) {
    const err = new Error(`vault ${path} -> ${res.status}: ${(j.errors || []).join('; ')}`);
    err.status = res.status;
    throw err;
  }
  return j;
}

// ------------------------------------------------------------------ policy helpers
function roleForTarget(t) {
  if (!t || typeof t !== 'object') return null;
  for (const [name, r] of Object.entries(POLICY.roles)) {
    if ((r.targets[t.resource] || []).includes(t.operation)) return name;
  }
  return null;
}
const isApprover = (u) => u.roles.includes(POLICY.approver_role);
const isAnalyst = (u) => u.roles.includes(POLICY.analyst_role);

// ------------------------------------------------------------------ state (in memory: 1 replica, lab only)
const requests = new Map();
let seq = 0;
let aprSeq = 0;
const view = (r) => ({
  request_id: r.request_id, user: r.user, privileged_role: r.privileged_role,
  target: { resource: r.resource, operation: r.operation }, justification: r.justification,
  requested_duration: r.requested_duration, approval_status: r.status, approval_id: r.approval_id || null,
  approved_by: r.approved_by || null, created_at: new Date(r.created).toISOString(),
  expires_at: r.expires ? new Date(r.expires).toISOString() : null, vault_accessor: r.accessor || null,
});

// ------------------------------------------------------------------ app
const app = express();
app.use(express.json({ limit: '16kb' }));

app.get('/healthz', (_req, res) => res.json({ ok: true }));

// 1) Submit a privileged access request (handout §4.3 structure)
app.post('/requests', authn, (req, res) => {
  const b = req.body || {};
  const u = req.user;
  const request_id = `PAM-${String(++seq).padStart(4, '0')}`;
  const roleName = roleForTarget(b.target);
  const role = roleName ? POLICY.roles[roleName] : null;
  const dur = Number(b.requested_duration);
  const reasons = [];

  if (!role) reasons.push('unknown_target');
  else if (!u.roles.includes(role.eligible_role)) reasons.push('not_eligible');
  if (!u.mfa) reasons.push('mfa_required');
  if (!Number.isInteger(dur) || dur < 1) reasons.push('invalid_duration');
  else if (role && dur > role.max_minutes) reasons.push('duration_exceeds_max');
  if (typeof b.justification !== 'string' || b.justification.trim().length < 10) reasons.push('justification_required');
  if (b.user?.id && b.user.id !== u.id) reasons.push('user_mismatch'); // identity comes from the token, never from the body

  const base = {
    request_id, identity: ident(u), mfa: u.mfa, amr: u.amr,
    resource: b.target?.resource, operation: b.target?.operation, privileged_role: roleName,
    requested_duration: Number.isFinite(dur) ? dur : null, max_duration: role?.max_minutes ?? null,
    justification: typeof b.justification === 'string' ? b.justification.slice(0, 200) : null,
    source_ip: req.ip,
  };

  if (reasons.length) {
    const severity = (reasons.includes('user_mismatch') || reasons.includes('not_eligible') ||
      (reasons.includes('mfa_required') && role && u.roles.includes(role.eligible_role))) ? 'high' : 'medium';
    log({ event_type: 'pam_request_denied', ...base, outcome: 'denied', severity, reasons });
    return res.status(403).json({ request_id, approval_status: 'denied', reasons });
  }

  const r = {
    ...base, user: u.id, role, created: Date.now(),
    status: role.approval_required ? 'pending' : 'approved',
  };
  requests.set(request_id, r);

  if (role.approval_required) {
    log({ event_type: 'pam_request_pending_approval', ...base, outcome: 'pending', severity: 'low' });
    return res.status(202).json({ request_id, approval_status: 'pending', approver_role: POLICY.approver_role });
  }
  r.approved_by = 'auto-policy';
  r.decided = Date.now();
  log({ event_type: 'pam_request_approved', ...base, approved_by: 'auto-policy', outcome: 'approved', severity: 'low' });
  return res.status(201).json({ request_id, approval_status: 'approved', approved_by: 'auto-policy', next: `POST /requests/${request_id}/activate` });
});

// 2) Approver decision (4-eyes: approver role + MFA + not the requester)
function decide(approve) {
  return (req, res) => {
    const r = requests.get(req.params.id);
    const u = req.user;
    if (!r) return res.status(404).json({ error: 'unknown_request' });
    const reasons = [];
    if (!isApprover(u)) reasons.push('approver_not_authorized');
    if (!u.mfa) reasons.push('approver_mfa_required');
    if (u.id === r.user) reasons.push('self_approval_forbidden');
    if (r.status !== 'pending') reasons.push('request_not_pending');
    if (reasons.length) {
      log({ event_type: 'pam_approval_rejected', request_id: r.request_id, identity: ident(u), requester: r.user,
        privileged_role: r.privileged_role, outcome: 'denied', reasons, source_ip: req.ip,
        severity: (reasons.includes('self_approval_forbidden') || reasons.includes('approver_not_authorized')) ? 'high' : 'medium' });
      return res.status(403).json({ request_id: r.request_id, error: 'approval_rejected', reasons });
    }
    r.status = approve ? 'approved' : 'rejected';
    r.approved_by = u.id;
    r.approval_id = `APR-${String(++aprSeq).padStart(4, '0')}`;
    r.decided = Date.now();
    log({ event_type: approve ? 'pam_request_approved' : 'pam_request_rejected', request_id: r.request_id,
      identity: ident(u), requester: r.user, privileged_role: r.privileged_role, resource: r.resource,
      operation: r.operation, approval_id: r.approval_id, approved_by: u.id,
      outcome: approve ? 'approved' : 'denied', severity: 'low', source_ip: req.ip });
    return res.json({ request_id: r.request_id, approval_status: r.status, approval_id: r.approval_id, decided_by: u.id });
  };
}
app.post('/requests/:id/approve', authn, decide(true));
app.post('/requests/:id/reject', authn, decide(false));

// 3) Requester activates an approved request -> short-lived Vault token (TTL starts now)
app.post('/requests/:id/activate', authn, async (req, res) => {
  const r = requests.get(req.params.id);
  const u = req.user;
  if (!r) return res.status(404).json({ error: 'unknown_request' });
  const reasons = [];
  if (u.id !== r.user) reasons.push('not_requester');
  if (!u.mfa) reasons.push('mfa_required');
  if (r.status !== 'approved') reasons.push(`request_${r.status}`);
  else if (Date.now() - r.decided > POLICY.approval_valid_minutes * 60000) { r.status = 'approval_expired'; reasons.push('approval_expired'); }
  if (reasons.length) {
    log({ event_type: 'pam_activation_denied', request_id: r.request_id, identity: ident(u), requester: r.user,
      privileged_role: r.privileged_role, outcome: 'denied', reasons, source_ip: req.ip,
      severity: reasons.includes('not_requester') ? 'high' : 'medium' });
    return res.status(403).json({ request_id: r.request_id, error: 'activation_denied', reasons });
  }
  try {
    const v = await vcall('/v1/auth/token/create/jit', {
      policies: [r.role.vault_policy],
      ttl: `${r.requested_duration}m`,
      explicit_max_ttl: `${r.requested_duration}m`,
      renewable: false,
      display_name: `jit-${r.user}-${r.privileged_role}`,
      meta: { request_id: r.request_id, user: r.user, approved_by: r.approved_by, approval_id: r.approval_id || 'auto' },
    });
    r.status = 'active';
    r.accessor = v.auth.accessor;
    r.activated = Date.now();
    r.expires = r.activated + r.requested_duration * 60000;
    log({ event_type: 'pam_privilege_granted', request_id: r.request_id, identity: ident(u), mfa: u.mfa, amr: u.amr,
      privileged_role: r.privileged_role, resource: r.resource, operation: r.operation,
      vault_policy: r.role.vault_policy, granted_duration: r.requested_duration,
      expires_at: new Date(r.expires).toISOString(), approved_by: r.approved_by,
      approval_id: r.approval_id || null, vault_accessor: r.accessor,
      outcome: 'granted', severity: 'medium', source_ip: req.ip });
    return res.status(201).json({
      request_id: r.request_id, approval_status: 'active', vault_token: v.auth.client_token,
      vault_policy: r.role.vault_policy, ttl_minutes: r.requested_duration,
      expires_at: new Date(r.expires).toISOString(), renewable: false,
    });
  } catch (e) {
    log({ event_type: 'pam_activation_failed', request_id: r.request_id, identity: ident(u), outcome: 'error', severity: 'high', detail: String(e.message).slice(0, 200) });
    return res.status(502).json({ error: 'vault_unavailable' });
  }
});

// 4) Manual revocation (requester, approver or security analyst = containment)
app.post('/requests/:id/revoke', authn, async (req, res) => {
  const r = requests.get(req.params.id);
  const u = req.user;
  if (!r) return res.status(404).json({ error: 'unknown_request' });
  if (!(u.id === r.user || isApprover(u) || isAnalyst(u))) {
    log({ event_type: 'pam_revoke_denied', request_id: r.request_id, identity: ident(u), outcome: 'denied', severity: 'medium', reasons: ['not_authorized'], source_ip: req.ip });
    return res.status(403).json({ error: 'not_authorized' });
  }
  if (r.status !== 'active') return res.status(409).json({ error: `request_${r.status}` });
  try {
    await vcall('/v1/auth/token/revoke-accessor', { accessor: r.accessor });
    r.status = 'revoked';
    r.revoked_by = u.id;
    log({ event_type: 'pam_privilege_revoked', request_id: r.request_id, identity: ident(u), requester: r.user,
      privileged_role: r.privileged_role, vault_accessor: r.accessor, revoked_by: u.id,
      reason: typeof req.body?.reason === 'string' ? req.body.reason.slice(0, 200) : 'manual',
      outcome: 'revoked', severity: 'low', source_ip: req.ip });
    return res.json({ request_id: r.request_id, approval_status: 'revoked', revoked_by: u.id });
  } catch (e) {
    log({ event_type: 'pam_revoke_failed', request_id: r.request_id, identity: ident(u), outcome: 'error', severity: 'high', detail: String(e.message).slice(0, 200) });
    return res.status(502).json({ error: 'vault_unavailable' });
  }
});

// 5) Read-only views (never return tokens)
app.get('/requests/:id', authn, (req, res) => {
  const r = requests.get(req.params.id);
  const u = req.user;
  if (!r) return res.status(404).json({ error: 'unknown_request' });
  if (!(u.id === r.user || isApprover(u) || isAnalyst(u))) return res.status(403).json({ error: 'not_authorized' });
  return res.json(view(r));
});
app.get('/sessions', authn, (req, res) => {
  const u = req.user;
  const all = [...requests.values()];
  const mine = isApprover(u) || isAnalyst(u) ? all : all.filter((r) => r.user === u.id);
  return res.json({ active: mine.filter((r) => r.status === 'active').map(view),
    pending: mine.filter((r) => r.status === 'pending').map(view) });
});

// ------------------------------------------------------------------ expiry sweeper
setInterval(async () => {
  const now = Date.now();
  for (const r of requests.values()) {
    if (r.status === 'active' && now >= r.expires) {
      r.status = 'expired';
      let vault_confirmed_invalid = null;
      try { await vcall('/v1/auth/token/lookup-accessor', { accessor: r.accessor }); vault_confirmed_invalid = false; }
      catch (e) { vault_confirmed_invalid = e.status === 400 || e.status === 403 || e.status === 404; }
      log({ event_type: 'pam_privilege_expired', request_id: r.request_id, identity: { id: r.user, type: 'human' },
        privileged_role: r.privileged_role, vault_accessor: r.accessor, expired_at: new Date(r.expires).toISOString(),
        vault_confirmed_invalid, outcome: 'expired', severity: 'info' });
    } else if (r.status === 'pending' && now - r.created > POLICY.pending_timeout_minutes * 60000) {
      r.status = 'timed_out';
      log({ event_type: 'pam_request_timed_out', request_id: r.request_id, identity: { id: r.user, type: 'human' },
        privileged_role: r.privileged_role, outcome: 'denied', severity: 'low' });
    }
  }
}, CFG.sweepMs).unref();

app.listen(CFG.port, async () => {
  log({ event_type: 'pam_controller_started', outcome: 'success', severity: 'info',
    roles: Object.keys(POLICY.roles), approver_role: POLICY.approver_role });
  try {
    await vaultLogin();
    log({ event_type: 'pam_vault_login', outcome: 'success', severity: 'info', vault_role: CFG.vaultRole });
  } catch (e) {
    log({ event_type: 'pam_vault_login', outcome: 'error', severity: 'high', detail: String(e.message).slice(0, 200) });
  }
});

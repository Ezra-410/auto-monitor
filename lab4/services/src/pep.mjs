// Policy Enforcement Point: ask OPA, enforce the answer. Fail-closed.
import { log } from "./log.mjs";

const OPA_BASE = process.env.OPA_URL || "http://opa.conote-app.svc.cluster.local:8181/v1/data";
const OPA_TIMEOUT_MS = Number(process.env.OPA_TIMEOUT_MS || 2000);  // handout: 500 ms; WSL/kind needs more
const SERVICE = process.env.SERVICE_NAME || "unknown";

export function pep(policy, action, resourceType, loadResource) {
  return async (req, res, next) => {
    let resource = { type: resourceType };
    if (req.params?.id) resource.id = req.params.id;
    if (loadResource) {
      let r;
      try { r = await loadResource(req); }
      catch (e) {
        log("pep_error", { pep: SERVICE, stage: "resource_lookup", err: e.message });
        return res.status(503).json({ error: "resource_unavailable" });
      }
      if (r === null) return res.status(404).json({ error: "not_found" });
      resource = { ...resource, ...r };
    }

    const input = {
      user: { id: req.user?.id, role: req.user?.role, authenticated: req.user?.authenticated === true },
      action,
      resource,
      context: { mfa: req.user?.mfa === true, ip: req.ip, time: new Date().toISOString() },
    };

    const t0 = Date.now();
    try {
      const r = await fetch(`${OPA_BASE}/${policy}`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ input }),
        signal: AbortSignal.timeout(OPA_TIMEOUT_MS),
      });
      if (!r.ok) {
        log("pep_error", { pep: SERVICE, stage: "opa_status", status: r.status });
        return res.status(503).json({ error: "policy_unavailable" });
      }
      const body = await r.json();
      const allow = body?.result?.allow === true;          // ONLY exact true allows
      log("pep_decision", {
        pep: SERVICE, policy, user: input.user.id, role: input.user.role, mfa: input.context.mfa,
        action, resource, allow, reasons: body?.result?.reasons ?? null,
        decision_id: body?.decision_id, opa_ms: Date.now() - t0,
      });
      if (allow) return next();
      return res.status(403).json({ error: "forbidden" });
    } catch (e) {                                           // OPA down / timeout / bad JSON
      log("pep_error", { pep: SERVICE, stage: "opa_call", err: e.name, opa_ms: Date.now() - t0 });
      return res.status(503).json({ error: "policy_unavailable" });
    }
  };
}

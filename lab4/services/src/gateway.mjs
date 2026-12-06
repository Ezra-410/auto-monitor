// API Gateway = PEP #1 (coarse, at the edge). Forwards only what OPA allows.
import express from "express";
import { authenticate } from "./auth.mjs";
import { pep } from "./pep.mjs";
import { log } from "./log.mjs";

const P = "conote/gateway/decision";
const DOCS = process.env.DOCUMENTS_URL || "http://documents.conote-app:8080";
const ADMIN = process.env.ADMIN_URL || "http://admin.conote-app:8080";
const UPSTREAM_TIMEOUT_MS = Number(process.env.UPSTREAM_TIMEOUT_MS || 6000); // > PEP OPA timeout + DB time (finding L4-F01)

const app = express();
app.use(express.json());
app.get("/health", (_q, s) => s.json({ ok: true }));
app.use(authenticate);

async function forward(base, req, res) {
  try {
    const r = await fetch(base + req.originalUrl, {
      method: req.method,
      headers: { authorization: req.headers.authorization, "content-type": "application/json" },
      body: ["GET", "HEAD", "DELETE"].includes(req.method) ? undefined : JSON.stringify(req.body ?? {}),
      signal: AbortSignal.timeout(UPSTREAM_TIMEOUT_MS),
    });
    res.status(r.status).type("application/json").send(await r.text());
  } catch (e) {
    log("upstream_error", { base, err: e.name });
    res.status(502).json({ error: "upstream_unavailable" });
  }
}
const to = (base) => (req, res) => forward(base, req, res);

app.post("/documents",            pep(P, "create", "document"), to(DOCS));
app.get("/documents/:id",         pep(P, "read",   "document"), to(DOCS));
app.put("/documents/:id",         pep(P, "update", "document"), to(DOCS));
app.delete("/documents/:id",      pep(P, "delete", "document"), to(DOCS));
app.post("/documents/:id/share",  pep(P, "share",  "document"), to(DOCS));

app.get("/admin/users",               pep(P, "list_users",   "admin"), to(ADMIN));
app.post("/admin/users/:id/disable",  pep(P, "disable_user", "admin"), to(ADMIN));
app.get("/admin/audit",               pep(P, "audit_read",   "admin"), to(ADMIN));

app.use((_q, s) => s.status(404).json({ error: "no_route" }));
app.listen(8080, () => log("started", { port: 8080 }));

// Admin service = PEP #3 (high-impact operations: admin role + MFA, re-checked here)
import express from "express";
import { authenticate } from "./auth.mjs";
import { pep } from "./pep.mjs";
import { pool } from "./db.mjs";
import { log } from "./log.mjs";

const P = "conote/authz/decision";
const app = express();
app.use(express.json());
app.get("/health", (_q, s) => s.json({ ok: true }));
app.use(authenticate);

app.get("/admin/users", pep(P, "list_users", "admin"), async (req, res) => {
  const { rows } = await pool.query("SELECT DISTINCT owner AS username FROM documents ORDER BY 1");
  log("LIST_USERS EXECUTED", { by: req.user.id });
  res.json(rows);
});

app.post("/admin/users/:id/disable", pep(P, "disable_user", "admin"), async (req, res) => {
  log("DISABLE_USER EXECUTED", { target: req.params.id, by: req.user.id });   // simulated in the lab
  res.json({ user: req.params.id, disabled: true });
});

app.get("/admin/audit", pep(P, "audit_read", "admin"), async (req, res) => {
  log("AUDIT_READ EXECUTED", { by: req.user.id });
  res.json({ note: "audit trail = OPA decision logs + pep_decision logs" });
});

app.use((err, _q, res, _n) => { log("error", { err: err.message }); res.status(500).json({ error: "internal" }); });
app.listen(8080, () => log("started", { port: 8080 }));

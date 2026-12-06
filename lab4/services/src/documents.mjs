// Documents service = PEP #2 (fine-grained: owner check). Works even if the gateway is bypassed.
import express from "express";
import crypto from "node:crypto";
import { authenticate } from "./auth.mjs";
import { pep } from "./pep.mjs";
import { pool } from "./db.mjs";
import { log } from "./log.mjs";

const P = "conote/authz/decision";
const app = express();
app.use(express.json());
app.get("/health", (_q, s) => s.json({ ok: true }));
app.use(authenticate);

// Resource attributes for OPA come from the DB, never from the client
const loadDoc = async (req) => {
  const { rows } = await pool.query("SELECT id, owner FROM documents WHERE id = $1", [req.params.id]);
  return rows[0] ? { id: rows[0].id, owner: rows[0].owner } : null;
};

app.post("/documents", pep(P, "create", "document"), async (req, res) => {
  const id = "doc-" + crypto.randomBytes(4).toString("hex");
  await pool.query("INSERT INTO documents (id, owner, title, body) VALUES ($1,$2,$3,$4)",
    [id, req.user.id, req.body?.title || "untitled", req.body?.body || ""]);
  log("CREATE EXECUTED", { id, by: req.user.id });
  res.status(201).json({ id, owner: req.user.id });
});

app.get("/documents/:id", pep(P, "read", "document", loadDoc), async (req, res) => {
  const { rows } = await pool.query("SELECT id, owner, title, body, updated_at FROM documents WHERE id = $1", [req.params.id]);
  log("READ EXECUTED", { id: req.params.id, by: req.user.id });
  res.json(rows[0]);
});

app.put("/documents/:id", pep(P, "update", "document", loadDoc), async (req, res) => {
  await pool.query("UPDATE documents SET title = COALESCE($2, title), body = COALESCE($3, body), updated_at = now() WHERE id = $1",
    [req.params.id, req.body?.title ?? null, req.body?.body ?? null]);
  log("UPDATE EXECUTED", { id: req.params.id, by: req.user.id });
  res.json({ id: req.params.id, updated: true });
});

app.delete("/documents/:id", pep(P, "delete", "document", loadDoc), async (req, res) => {
  await pool.query("DELETE FROM documents WHERE id = $1", [req.params.id]);
  log("DELETE EXECUTED", { id: req.params.id, by: req.user.id });
  res.json({ id: req.params.id, deleted: true });
});

app.post("/documents/:id/share", pep(P, "share", "document", loadDoc), async (req, res) => {
  log("SHARE EXECUTED", { id: req.params.id, by: req.user.id, with: req.body?.with ?? null });
  res.json({ id: req.params.id, shared: true });
});

app.use((err, _q, res, _n) => { log("error", { err: err.message }); res.status(500).json({ error: "internal" }); });
app.listen(8080, () => log("started", { port: 8080 }));

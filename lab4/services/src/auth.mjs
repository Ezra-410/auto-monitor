// Authentication: verify the Keycloak access token locally against the realm's JWKS
import fs from "node:fs";
import { createLocalJWKSet, jwtVerify } from "jose";
import { log } from "./log.mjs";

const jwks = createLocalJWKSet(JSON.parse(fs.readFileSync(process.env.JWKS_FILE || "/etc/conote/jwks.json", "utf8")));
const ISSUER = process.env.OIDC_ISSUER;                 // https://keycloak.conote.local:8543/realms/conote
const AUDIENCE = process.env.OIDC_AUDIENCE || "conote-api";
const ADMIN_ROLE = process.env.ADMIN_ROLE || "conote-admin";
const SECOND_FACTORS = new Set(["otp", "hwk", "mfa"]); // amr values that prove a 2nd factor

export async function authenticate(req, res, next) {
  const m = (req.headers.authorization || "").match(/^Bearer (.+)$/);
  if (!m) return res.status(401).json({ error: "missing_token" });
  try {
    const { payload } = await jwtVerify(m[1], jwks, { issuer: ISSUER, audience: AUDIENCE, clockTolerance: 30 });
    const roles = payload.realm_access?.roles || [];
    const amr = Array.isArray(payload.amr) ? payload.amr : [];
    req.user = {
      id: payload.preferred_username,
      sub: payload.sub,
      role: roles.includes(ADMIN_ROLE) ? "admin" : "user",
      authenticated: true,
      mfa: amr.some((a) => SECOND_FACTORS.has(a)),
      amr,
    };
    next();
  } catch (e) {
    log("authn_failed", { reason: e.code || e.message });
    res.status(401).json({ error: "invalid_token" });
  }
}

# Lab 4 — Validation report T1–T12

Run: 2026-12-06T14:23:58+01:00 · cluster kind-conote-zt · OPA 1.23.0 · Calico · Istio 1.32.1 (STRICT) · services conote-lab4:0.3

| ID | Layer | Scenario | Expected | Observed | Status |
|---|---|---|---|---|---|
| T1 | OPA | owner updates own document | `true` | `true` | **OK** |
| T2 | OPA | user updates someone else's document | `false` | `false` | **OK** |
| T3 | OPA | admin without MFA on admin operation | `false` | `false` | **OK** |
| T4 | OPA | input without user / without role | `false` | `false` | **OK** |
| T5 | PEP | alice updates bob's note via gateway (403, log absent) | `403/exec=0` | `403/exec=0` | **OK** |
| T6 | PEP | OPA scaled to 0, owner updates own note (503, nothing run) | `503/exec=0` | `503/exec=0` | **OK** |
| C1 | control | after OPA restore, owner reads own note | `200` | `200` | **OK** |
| T7 | PEP+Net | attacker pod in app zone -> documents:8080 directly | `BLOCKED*` | `BLOCKED(timeout)` | **OK** |
| T8 | Network | api-gateway -> db:5432 | `BLOCKED*` | `BLOCKED(timeout)` | **OK** |
| C2 | control | documents -> db:5432 (allowed flow) | `OPEN` | `OPEN` | **OK** |
| T9 | Network | throwaway pod (default ns) -> db:5432 | `BLOCKED*` | `BLOCKED(timeout)` | **OK** |
| T10 | mTLS | client WITHOUT certificate -> documents (reset) | `000` | `000` | **OK** |
| T11 | mTLS | valid cert, unlisted identity sa/intruder -> documents | `403` | `403` | **OK** |
| T12 | Combined | compromised app-zone pod -> db and admin (blocked) | `a=BLOCKED b=BLOCKED c=BLOCKED` | `a=BLOCKED b=BLOCKED c=BLOCKED` | **OK** |

T12 detail: a) BLOCKED(timeout) · b) BLOCKED(timeout) · c) BLOCKED(timeout) · e) forged OPA query from compromised documents → `true`

## Findings and corrective actions

| ID | Finding | Action |
|---|---|---|
| L4-F01 | 502 returned to the client while documents still executed CREATE (gateway upstream timeout 3 s < PEP 2 s + DB) | **Fixed** (v0.3): gateway upstream timeout 6 s, PEP→OPA 2 s. Residual: idempotency key for POST |
| L4-F02 | OPA trusts the input sent by a PEP: a compromised PEP (documents) can forge `role=admin, mfa=true` and get `true` (T12-e) | Contained here: admin is reachable only by the api-gateway identity (NetworkPolicy + Istio AuthZ). Improvement: PEPs send the raw JWT and OPA verifies it itself (`io.jwt.decode_verify` with the JWKS) |
| L4-F03 | documents holds DB credentials that can read every note | Blast radius of a documents compromise. Improvement: per-service DB roles + Postgres row-level security on `owner` |
| L4-F04 | Lab-only shortcuts: password-grant client `conote-lab4-cli`, temporary Keycloak admin `kcadmin`, JWKS copied into a ConfigMap | Disable `conote-lab4-cli` after the lab; create a permanent admin (Lab 2 M7); automate JWKS refresh or let OPA fetch it |

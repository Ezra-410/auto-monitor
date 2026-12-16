# Lab 5 – M1 Identity Inventory (Co-Note)

> Plain words: before giving out keys, we list **every person** and **every program** that can
> touch Co-Note, what they normally need, and what they may *ask* for temporarily.

## 1. Human identities (Keycloak realm `conote`)

| User | Source | MFA enrolled | Baseline role (permanent) | JIT eligibility (temporary, on request) | Lab test purpose |
|---|---|---|---|---|---|
| student01 | LDAP (read-only) | OTP + WebAuthn passkey | conote-developer | System Admin (30 min), Database Admin (15 min) | P3 approved JIT, P4, P5, P6 |
| admin01 | LDAP | **none** | conote-user | System Admin (30 min), Security Admin (20 min) | P2: admin without MFA → denied |
| student02 | LDAP | OTP | conote-user | – | P1 standard user denied; A5 "compromised account" |
| teacher01 | LDAP | OTP | pam-approver | – (approves, cannot request) | Approval step (4-eyes) |
| support01 | LDAP | none | conote-security-analyst | – | SIEM investigation (read-only) |
| teacher02 | LDAP | none | conote-developer | – | Normal baseline user |
| testuser | **Local** (LDAP is READ_ONLY) | none | conote-user | – | A3 credential stuffing, A4 OAuth consent (disposable) |

**Before Lab 5:** `student01` held `conote-admin` **permanently** (Lab 4). In M2 this is removed;
`conote-admin` is only ever granted **temporarily** by the JIT workflow.

## 2. Machine identities (Kubernetes service accounts → SPIFFE IDs)

Trust domain: **`conote.local`** · ID format `spiffe://conote.local/ns/<namespace>/sa/<serviceaccount>`

| Handout name | Service account | Namespace / zone | Workload | Status | Needs secrets from Vault |
|---|---|---|---|---|---|
| sa-api-gateway | api-gateway | conote-gateway / gateway | API Gateway (PEP) | exists (Lab 4) | `secret/conote/api-gateway` |
| sa-documents | documents | conote-app / app | Documents service | exists | `secret/conote/documents` + dynamic DB creds (read/write `documents`) |
| – | admin | conote-app / app | Admin API | exists | `secret/conote/admin/*` (only during JIT) |
| sa-notifications | notifications | conote-app / app | Notifications service | **new (M3)** | `secret/conote/notifications` only |
| sa-reporting | reporting | conote-app / app | Reporting service | **new (M3)** | dynamic DB creds (**read-only**) |
| sa-database-backup | database-backup | conote-data / data | Backup job | **new (M3)** | dynamic DB creds (backup role) |
| – | opa | conote-app / app | OPA (PDP) | exists | none |
| – | db | conote-data / data | PostgreSQL | exists | – (credential *target*) |

## 3. Security infrastructure identities (new)

| Identity | Namespace / zone | Role |
|---|---|---|
| vault | conote-security / security | Secrets + short-lived credentials (M2–M3) |
| pam-controller | conote-security / security | Receives JIT requests, checks identity/MFA/approval, asks Vault for short tokens (M2) |
| spire-server, spire-agent | conote-security / security (+ node) | Workload attestation, SVID issuance (M4) |
| elastic, kibana, log collector | conote-monitoring / monitoring | SIEM (M5) |
| Keycloak (+ LDAP, DB) | Docker, outside cluster (`:8543`) | Human IdP – SSO + MFA (Labs 2–3) |

## 4. Trust boundaries

| Boundary | Inside | Crossing it requires |
|---|---|---|
| Internet / laptop → cluster | users, Postman, browser | Keycloak token (OIDC) at the gateway |
| gateway ↔ app ↔ data zones | Co-Note services | NetworkPolicy + Istio mTLS + SPIFFE principal (Lab 4), SPIRE SVID (M4) |
| app → security zone (Vault) | services asking for secrets | Kubernetes SA token → Vault role bound to that SA |
| human → privileged access | admins | Keycloak MFA + eligibility role + approval + **time-limited** Vault token |
| everything → monitoring zone | logs/events | one-way: events flow in, nothing flows out |

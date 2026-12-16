# Lab 5 – Access Matrix (PAM model)

## 1. Roles (handout §4.2)

| Role | Permissions | Duration | MFA | Approval | Who holds / may request |
|---|---|---|---|---|---|
| Standard User (`conote-user`) | Normal Co-Note operations (own notes) | Permanent baseline | per realm policy | – | admin01, student02, testuser |
| Developer (`conote-developer`) | Development resources (non-prod) | Permanent baseline | per realm policy | – | student01, teacher02 |
| Security Analyst (`conote-security-analyst`) | Read SIEM / security logs, investigate | Permanent baseline | per realm policy | – | support01 |
| **System Administrator** | Manage approved infra resources (`secret/conote/admin/*` read, conote-app ops) | **JIT ≤ 30 min** | **required** | auto-approved (low impact, still logged) | eligible: student01, admin01 |
| **Database Administrator** | Approved DB administration (dynamic DB admin creds) | **JIT ≤ 15 min** | **required** | **required** (pam-approver, not self) | eligible: student01 |
| **Security Administrator** | Manage security configuration (Vault policies – read/list) | **JIT ≤ 20 min** | **required** | **required** (pam-approver, not self) | eligible: admin01 |
| Approver (`pam-approver`) | Approve/deny others' JIT requests | Permanent | required | – | teacher01 |

Durations are laboratory limits, not universal standards (handout §4.2).

## 2. JIT authorization conditions (all must be true)

1. Valid Keycloak token (signature, issuer, audience, not expired).
2. User holds the matching `pam-eligible-*` role.
3. Token `amr` contains `otp` or `hwk` (MFA performed).
4. Requested resource + operation belong to that privileged role.
5. `requested_duration` ≤ role maximum → otherwise **rejected** (never silently extended).
6. If approval is required: an approval record exists from a **different** user holding `pam-approver`.
7. Result = Vault token with `ttl` = `explicit_max_ttl` = approved duration (cannot be renewed past it).
8. Every request, decision, grant, expiry and revocation is logged (→ SIEM in M5).

## 3. Planned PAM tests (handout §4.6)

| Test | Who | Scenario | Expected |
|---|---|---|---|
| P1 | student02 | Standard user requests admin access | **Denied** (not eligible) |
| P2 | admin01 | Eligible admin requests access, no MFA | **Denied** (mfa=false) |
| P3 | student01 | Eligible + MFA + approved request | **Granted temporarily** |
| P4 | student01 | Requests 120 min for DBA (max 15) | **Rejected** |
| P5 | student01 | Token reaches expiry | Access no longer valid |
| P6 | admin action | Manual revocation | Token invalid |

## 4. Service-to-permission matrix (draft – implemented in M3)

| Service account | Allowed | Explicitly denied |
|---|---|---|
| api-gateway | read `secret/conote/api-gateway` | all other secret paths, DB creds |
| documents | read `secret/conote/documents`; DB creds role `documents-rw` | notifications/reporting secrets |
| notifications | read `secret/conote/notifications` | **`secret/conote/documents`** (handout §5.4), DB creds |
| reporting | DB creds role `reporting-ro` (SELECT only) | write to DB, other secrets |
| database-backup | DB creds role `backup` | application secrets |
| admin | `secret/conote/admin/*` only through a JIT token | everything else |

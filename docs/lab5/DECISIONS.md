# Lab 5 (CLO 5) – Decisions log

| ID | Decision | Reason |
|----|----------|--------|
| L5-D01 | Lab 5 lives in `lab5/` + `docs/lab5/` on branch `module2-sso` of Ezra-410/auto-monitor | Same repo/branch as Labs 2–4; handout's `conote-security/` layout kept inside `lab5/` |
| L5-D02 | Reuse kind cluster `conote-zt` (Calico + Istio) from Lab 4 | Handout §3.1 allows reuse of CLO 4 environment |
| L5-D03 | Reuse existing `conote-app` namespace; create only `conote-security` (zone=security) and `conote-monitoring` (zone=monitoring) | `conote-app` already exists from Lab 4 |
| L5-D04 | SIEM = Elastic (Elasticsearch + Kibana, single node, capped heap) in `conote-monitoring` | Free, used in CYB 319, fits 11 GiB free RAM; handout requires exactly one SIEM |
| L5-D05 | Reuse existing Keycloak users (admin01, student01, student02, support01, teacher01, teacher02) | Already federated from LDAP; student01/student02/teacher01 already have MFA |
| L5-D06 | Eligibility model: permanent `pam-eligible-*` roles mean "may REQUEST", never "has" privilege | Least privilege: privilege only exists inside a time-limited JIT grant |
| L5-D07 | New disposable `testuser` created **locally** in Keycloak | LDAP federation is READ_ONLY (syncRegistrations=false); avoids locking real accounts in A3 |
| L5-D08 | Keep Lab 4 service-account names (api-gateway, documents, admin); add notifications, reporting, database-backup | Istio AuthorizationPolicies + SPIFFE principals already depend on them |
| L5-D09 | SPIFFE trust domain `conote.local` | Handout §6.2 examples |
| L5-D10 | Approval: DBA + SecAdmin need a pam-approver (not self); SysAdmin auto-approved but MFA + TTL + logged | "Requires approval for sensitive operations" (handout §4.5) |
| L5-D11 | `conote-admin` stays as a role but its permanent assignment to student01 is removed in M2 | "Administrative privileges are not permanently assigned" (handout §1.4) |
| L5-D16 | Custom PAM/JIT controller (Node 22, express 5, jose 6) in `conote-security`, image `conote-lab5-pam:0.1` | Handout §4.4: a separate PAM workflow handles requests/approval/lifecycle; Vault only issues credentials |
| L5-D17 | JIT rules are data (`lab5/pam/policies/jit-policy.json` → ConfigMap): target→role mapping, eligibility, MFA (amr otp/hwk), max duration, approval | Policy reviewable in Git, changeable without code changes |
| L5-D18 | Requests exceeding the role maximum are **rejected**, never silently shortened; Vault `jit` role caps at 30m as a second barrier | "Cannot extend privileges by modifying the duration" (handout §4.5); defence in depth |
| L5-D19 | Controller authenticates to Vault with its Kubernetes service account (`auth/kubernetes/role/pam-controller`); its policy can only create/lookup/revoke JIT tokens, read no secret | No stored credential; least privilege for the PAM component itself |
| L5-D20 | Identity always taken from the verified token, never from the request body (`user_mismatch` → denied, high) | Prevents identity spoofing in requests |
| L5-D21 | Request store in memory, 1 replica; reached via `kubectl port-forward` (:8090) | Laboratory simplification; production would use a database + ingress with TLS |
| L5-D22 | P2 subject = teacher02 (granted `pam-eligible-sysadmin`, no MFA) instead of admin01 | admin01 LDAP password is SSHA-hashed and unknown; LDAP is read-only from Keycloak |
| L5-F01 | **Finding:** direct-grant (CLI) tokens carry `amr: []` even when OTP is entered → PAM denies (`mfa_required`). MFA proof only comes from the browser flow | Fail-closed, correct behaviour; privileged requests must use browser (MFA) login |
| L5-F01 | **Finding:** direct-grant (CLI) tokens carry `amr: []` even when OTP is entered -> PAM denies `mfa_required`. MFA proof only comes from the browser flow | Fail-closed, correct; privileged requests must use browser (MFA) login. P2-P6 rerun with Postman tokens: PENDING |

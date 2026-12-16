# Lab 5 (CLO 5) – Decisions log

| ID | Decision | Reason |
|----|----------|--------|
| L5-D01 | Lab 5 lives in `lab5/` + `docs/lab5/` on branch `module2-sso` of Ezra-410/auto-monitor | Same repo/branch as Labs 2–4; handout's `conote-security/` layout kept inside `lab5/` |
| L5-D02 | Reuse kind cluster `conote-zt` (Calico + Istio) from Lab 4 | Handout §3.1 allows reuse of CLO 4 environment |
| L5-D03 | Reuse existing `conote-app` namespace; create only `conote-security` (zone=security) and `conote-monitoring` (zone=monitoring) | `conote-app` already exists from Lab 4 |
| L5-D04 | SIEM choice: PENDING (decided before M5) | Must pick exactly one (handout §3.2) |

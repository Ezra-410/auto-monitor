# Lab 4 — Decisions log (Policy Control & Micro-segmentation)

| ID | Decision | Why |
|---|---|---|
| L4-D01 | Lab services are small Node services (`api-gateway`, `documents` = Co-Note notes, `admin`) + Postgres, using real tokens from the Keycloak realm `conote` | Matches the handout's PEP code; porting Spring Boot/Nuxt to Kubernetes is out of scope; still reuses Lab 2/3 identity |
| L4-D02 | Cluster = kind `conote-zt` with Calico (not minikube, not kindnet) | minikube refused the Docker driver on WSL; kindnet does not enforce NetworkPolicies, so isolation tests would falsely "pass" |
| L4-D03 | Raised kubeadm timeouts in `lab4/k8s/kind-conote.yaml` (control-plane/kubelet 10m, API/etcd calls 5m) | First start on Docker Desktop/WSL was slow; kubeadm failed with "could not bootstrap the admin user ... context deadline" |
| L4-D04 | Calico v3.33.1 installed with `kubectl create` (not `apply`) | Calico CRDs are too large for apply's annotation; create is correct for a first install |
| L4-D05 | Lab 4 lives in the `auto-monitor` fork, branch `module2-sso`, under `lab4/` and `docs/lab4/` | Same repo and branch as Labs 2–3 |
| L4-D06 | Separate cluster from the CYB 319 `csbc-lab` cluster; every command uses `--context kind-conote-zt` | Avoid applying Lab 4 objects to the wrong cluster |
| L4-D07 | While working on Lab 4, stop the Prowler (CYB 319) and Co-Note app containers; keep Keycloak + LDAP running | Only ~7 GB RAM was free; Keycloak is needed for real tokens in M2 |
| L4-D08 | OPA runs with `--ignore=.*` | A ConfigMap mount includes hidden `..data` copies of each file; OPA loaded the policy more than once and crash-looped. Adding the flag fixed it |
| L4-D09 | Gateway policy `conote.gateway` reuses `conote.authz` (coarse at edge, owner check in documents PEP) | The gateway cannot know a note's owner; one source of truth for rules |
| L4-D10 | Services verify JWTs against the realm JWKS exported into a ConfigMap | No pod→Keycloak traffic or in-cluster TLS trust needed; keeps M3 egress strict. Limitation: re-export after key rotation |
| L4-D11 | user.id = preferred_username; role = admin if realm role `conote-admin`; mfa = amr contains otp/hwk | Maps Keycloak claims to the handout's OPA input |
| L4-D12 | Test tokens: lab-only client `conote-lab4-cli` (password grant → amr pwd, no MFA) + Postman browser login for the MFA admin token | Scriptable tests; MFA token comes from the real Lab 3 MFA flow |
| L4-D13 | alice = student01, bob = teacher02, admin = student01 (Windows Hello) | Users that can log in today; student01 has a working passkey |
| L4-D14 | PEP OPA timeout = 2000 ms (env `OPA_TIMEOUT_MS`), full service DNS names | Measured 1368 ms for the first OPA call from the gateway (DNS search on kind/WSL) vs handout's 500 ms → false 503s. Still fail-closed: no answer in time = 503 |
| L4-D15 | AMR references on the ACTIVE steps of CoNote-MFA-Browser (pwd / hwk on CoNote 2nd factor WebAuthn / otp), max age 36000 s; end user sessions before taking an MFA token | Disabled duplicate steps never run; SSO cookie reuse produced `amr: []`. Fresh login now gives `amr: ["pwd","hwk"]` |
| L4-D16 | NetworkPolicies: default-deny in ALL three zones; flows opened per pod label (not whole namespace); OPA ingress from gateway + documents/admin; DNS to CoreDNS only; data zone has no egress | Tighter than the handout; fixes the handout bug where the service PEPs could not reach OPA; limits a compromised pod in any zone |
| L4-D17 | Istio 1.32.1, profile minimal, small resource requests; allow-istiod (15012) + DNS egress added in all zones (data zone now has DNS, still no other egress) | Our api-gateway is the entry point (no Istio ingress needed); sidecars must reach istiod; db sidecar stuck at Init:1/2 without DNS |
| L4-F01 | FINDING: first request after sidecar start returned 502 but documents still executed CREATE (gateway upstream timeout 3 s < downstream PEP 2 s + DB) | Fix in M5: gateway upstream timeout > PEP timeout + DB time; non-idempotent ops need an idempotency key |
| L4-F01-FIX | Gateway upstream timeout = 6000 ms (env `UPSTREAM_TIMEOUT_MS`), image conote-lab4:0.3 | Timeouts must grow from the inside out: PEP→OPA 2 s < gateway→service 6 s. Residual: non-idempotent POST could still double-run on client retry → idempotency key (future work) |

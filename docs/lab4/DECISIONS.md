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

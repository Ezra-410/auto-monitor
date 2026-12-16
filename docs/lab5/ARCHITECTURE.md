# Lab 5 – Identity Security Architecture (initial, M1)

```mermaid
flowchart TB
  subgraph EXT["Outside cluster (Docker)"]
    U["Humans: student01, admin01, student02, teacher01, support01, teacher02, testuser"]
    KC["Keycloak IdP - SSO + MFA (:8543)"]
    LDAP["OpenLDAP (read-only federation)"]
    U --> KC
    KC --- LDAP
  end

  subgraph SEC["conote-security (zone=security)"]
    PAM["PAM / JIT controller"]
    VAULT["HashiCorp Vault - secrets + short-lived tokens"]
    SPS["SPIRE Server - trust domain conote.local"]
  end

  subgraph GW["conote-gateway (zone=gateway)"]
    APIGW["api-gateway (PEP)"]
  end

  subgraph APP["conote-app (zone=app)"]
    DOC["documents"]
    ADM["admin API"]
    NOT["notifications (new)"]
    REP["reporting (new)"]
    OPA["OPA (PDP)"]
  end

  subgraph DATA["conote-data (zone=data)"]
    DB[("PostgreSQL")]
    BAK["database-backup (new)"]
  end

  subgraph MON["conote-monitoring (zone=monitoring)"]
    SIEM["Elastic SIEM + Kibana"]
  end

  SPA["SPIRE Agent (node)"]

  KC -- "token (role, amr)" --> PAM
  PAM -- "MFA + eligibility + approval OK -> TTL token" --> VAULT
  KC -- "token" --> APIGW
  APIGW -- "mTLS" --> DOC
  APIGW -- "mTLS" --> ADM
  DOC -- "decision" --> OPA
  DOC -- "dynamic creds" --> DB
  REP -- "read-only creds" --> DB
  DOC -. "SA login" .-> VAULT
  NOT -. "SA login" .-> VAULT
  REP -. "SA login" .-> VAULT
  BAK -. "SA login" .-> VAULT
  SPS --- SPA
  SPA -. "SVID" .-> DOC
  SPA -. "SVID" .-> APIGW
  KC -. "events" .-> SIEM
  PAM -. "events" .-> SIEM
  VAULT -. "audit" .-> SIEM
  SPS -. "events" .-> SIEM
  APIGW -. "events" .-> SIEM
```

**Legend:** solid = request/data path · dotted = identity issuance or telemetry.

**Separation of concerns (handout §2.3):** Keycloak *verifies people*, PAM/JIT *authorizes privilege
for a limited time*, Vault *holds and issues secrets*, SPIRE *proves which workload is which*,
the SIEM *watches all of them*.

# Baseline: Security Analyst - read investigation material, no secrets of applications
path "secret/data/conote/security/reports/*"     { capabilities = ["read"] }
path "secret/metadata/conote/security/reports/*" { capabilities = ["list"] }

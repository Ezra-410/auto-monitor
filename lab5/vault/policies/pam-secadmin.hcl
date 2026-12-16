# JIT role: Security Administrator (max 20 min) - review security configuration
path "sys/policies/acl"   { capabilities = ["list"] }
path "sys/policies/acl/*" { capabilities = ["read"] }
path "auth/token/roles/*" { capabilities = ["read", "list"] }

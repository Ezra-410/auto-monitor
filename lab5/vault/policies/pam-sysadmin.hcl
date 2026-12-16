# JIT role: System Administrator (max 30 min) - manage approved infrastructure resources
path "secret/data/conote/admin/*"     { capabilities = ["read"] }
path "secret/metadata/conote/admin/*" { capabilities = ["list"] }

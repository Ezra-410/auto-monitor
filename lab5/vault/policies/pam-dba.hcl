# JIT role: Database Administrator (max 15 min) - approved DB administration
path "database/creds/dba"           { capabilities = ["read"] }   # dynamic DB admin creds (engine added in M3)
path "secret/data/conote/dba/*"     { capabilities = ["read"] }
path "secret/metadata/conote/dba/*" { capabilities = ["list"] }

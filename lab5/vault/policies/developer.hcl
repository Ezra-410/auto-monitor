# Baseline: Developer - development secrets only, never admin/dba paths
path "secret/data/conote/dev/*"     { capabilities = ["read"] }
path "secret/metadata/conote/dev/*" { capabilities = ["list"] }

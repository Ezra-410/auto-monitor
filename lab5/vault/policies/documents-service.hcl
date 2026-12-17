# sa/documents (conote-app): own KV secret + read/write dynamic DB credentials
path "secret/data/conote/documents"  { capabilities = ["read"] }
path "database/creds/documents-rw"   { capabilities = ["read"] }
path "sys/leases/renew"              { capabilities = ["update"] }

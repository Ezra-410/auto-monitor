# The PAM/JIT controller itself: may ONLY mint tokens through the 'jit' token role,
# inspect and revoke them by accessor. It cannot read any secret.
path "auth/token/create/jit"      { capabilities = ["create", "update"] }
path "auth/token/lookup-accessor" { capabilities = ["update"] }
path "auth/token/revoke-accessor" { capabilities = ["update"] }
path "auth/token/roles/jit"       { capabilities = ["read"] }

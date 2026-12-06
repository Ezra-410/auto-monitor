package conote.gateway

import data.conote.authz
import rego.v1

# PEP #1 (edge): coarse check. Owner is unknown here -> fine check is done by the documents PEP.
default allow := false

document_actions := {"create", "read", "update", "delete", "share"}

# Any valid, authenticated user may reach the document routes
allow if {
	authz.valid_input
	input.resource.type == "document"
	input.action in document_actions
}

# Admin routes: apply the full admin rule already at the edge (role + MFA)
allow if {
	input.resource.type == "admin"
	authz.allow
}

decision := {"allow": allow, "reasons": authz.reasons}

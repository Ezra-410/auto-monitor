package conote.authz

import rego.v1

# Zero Trust: anything not explicitly allowed is denied
default allow := false

admin_actions := {"list_users", "disable_user", "audit_read"}

owner_actions := {"read", "update", "delete", "share"}

# All required attributes are present (missing => never allowed)
valid_input if {
	input.user.id
	input.user.role
	input.user.authenticated == true
	input.action
	input.resource.type
}

# Req 1 + 2: only the owner reads/updates/deletes/shares a document
allow if {
	valid_input
	input.resource.type == "document"
	input.action in owner_actions
	input.resource.owner == input.user.id
}

# Any authenticated user can create a document
allow if {
	valid_input
	input.resource.type == "document"
	input.action == "create"
}

# Req 3: admin operations need role admin AND MFA (context-aware)
allow if {
	valid_input
	input.user.role == "admin"
	input.resource.type == "admin"
	input.action in admin_actions
	input.context.mfa == true
}

# Denial reasons (for PEP logs and troubleshooting)
reasons contains "missing_or_invalid_attributes" if not valid_input

reasons contains "not_owner" if {
	valid_input
	input.resource.type == "document"
	input.action in owner_actions
	input.resource.owner != input.user.id
}

reasons contains "admin_requires_admin_role" if {
	valid_input
	input.resource.type == "admin"
	input.user.role != "admin"
}

reasons contains "admin_requires_mfa" if {
	valid_input
	input.resource.type == "admin"
	not input.context.mfa == true
}

# One call returns both the verdict and the why
decision := {"allow": allow, "reasons": reasons}

package conote.authz_test

import data.conote.authz
import rego.v1

alice := {"id": "alice", "role": "user", "authenticated": true}

root := {"id": "root", "role": "admin", "authenticated": true}

doc_alice := {"type": "document", "id": "doc-42", "owner": "alice"}

doc_bob := {"type": "document", "id": "doc-7", "owner": "bob"}

admin_res := {"type": "admin"}

# --- Owner rules (T1 / T2) ---
test_owner_can_read if authz.allow with input as {"user": alice, "action": "read", "resource": doc_alice}

test_owner_can_update if authz.allow with input as {"user": alice, "action": "update", "resource": doc_alice}

test_owner_can_delete if authz.allow with input as {"user": alice, "action": "delete", "resource": doc_alice}

test_other_cannot_read if not authz.allow with input as {"user": alice, "action": "read", "resource": doc_bob}

test_other_cannot_update if not authz.allow with input as {"user": alice, "action": "update", "resource": doc_bob}

test_other_cannot_delete if not authz.allow with input as {"user": alice, "action": "delete", "resource": doc_bob}

test_any_user_can_create if authz.allow with input as {"user": alice, "action": "create", "resource": {"type": "document"}}

test_unknown_action_denied if not authz.allow with input as {"user": alice, "action": "archive", "resource": doc_alice}

# --- Input validation (T4) ---
test_missing_user_denied if not authz.allow with input as {"action": "read", "resource": doc_alice}

test_missing_role_denied if not authz.allow with input as {"user": {"id": "alice", "authenticated": true}, "action": "read", "resource": doc_alice}

test_unauthenticated_denied if not authz.allow with input as {"user": {"id": "alice", "role": "user", "authenticated": false}, "action": "read", "resource": doc_alice}

# --- Admin + MFA (T3) ---
test_admin_needs_mfa if not authz.allow with input as {"user": root, "action": "list_users", "resource": admin_res, "context": {"mfa": false}}

test_admin_without_context_denied if not authz.allow with input as {"user": root, "action": "list_users", "resource": admin_res}

test_admin_with_mfa_allowed if authz.allow with input as {"user": root, "action": "list_users", "resource": admin_res, "context": {"mfa": true}}

test_user_cannot_do_admin_even_with_mfa if not authz.allow with input as {"user": alice, "action": "list_users", "resource": admin_res, "context": {"mfa": true}}

test_admin_unknown_action_denied if not authz.allow with input as {"user": root, "action": "drop_database", "resource": admin_res, "context": {"mfa": true}}

# --- Denial reasons ---
test_reason_not_owner if "not_owner" in authz.reasons with input as {"user": alice, "action": "update", "resource": doc_bob}

test_reason_missing_attrs if "missing_or_invalid_attributes" in authz.reasons with input as {"action": "read", "resource": doc_alice}

test_reason_admin_mfa if "admin_requires_mfa" in authz.reasons with input as {"user": root, "action": "list_users", "resource": admin_res, "context": {"mfa": false}}

test_reason_admin_role if "admin_requires_admin_role" in authz.reasons with input as {"user": alice, "action": "list_users", "resource": admin_res, "context": {"mfa": true}}

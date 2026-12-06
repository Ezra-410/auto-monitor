package conote.gateway_test

import data.conote.gateway
import rego.v1

alice := {"id": "alice", "role": "user", "authenticated": true}

root := {"id": "root", "role": "admin", "authenticated": true}

test_user_reaches_document_route if gateway.allow with input as {"user": alice, "action": "update", "resource": {"type": "document", "id": "doc-7"}}

test_unauthenticated_blocked_at_edge if not gateway.allow with input as {"user": {"id": "x", "role": "user", "authenticated": false}, "action": "read", "resource": {"type": "document"}}

test_no_user_blocked_at_edge if not gateway.allow with input as {"action": "read", "resource": {"type": "document"}}

test_unknown_action_blocked_at_edge if not gateway.allow with input as {"user": alice, "action": "archive", "resource": {"type": "document"}}

test_user_blocked_from_admin if not gateway.allow with input as {"user": alice, "action": "list_users", "resource": {"type": "admin"}, "context": {"mfa": true}}

test_admin_without_mfa_blocked_at_edge if not gateway.allow with input as {"user": root, "action": "list_users", "resource": {"type": "admin"}, "context": {"mfa": false}}

test_admin_with_mfa_passes_edge if gateway.allow with input as {"user": root, "action": "list_users", "resource": {"type": "admin"}, "context": {"mfa": true}}

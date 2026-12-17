# sa/notifications (conote-app): ONLY its own secret. Must NOT read secret/conote/documents (handout 5.4)
path "secret/data/conote/notifications" { capabilities = ["read"] }

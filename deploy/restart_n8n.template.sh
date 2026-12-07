#!/usr/bin/env bash
# Sanitised template: no secrets. Export the values before running.
set -euo pipefail
export N8N_USER_FOLDER="${N8N_USER_FOLDER:-/data/n8n}"
export DB_TYPE=postgresdb
export DB_POSTGRESDB_SCHEMA=public
export NODE_FUNCTION_ALLOW_EXTERNAL=libphonenumber-js,libphonenumber-js/max
export N8N_PORT="${N8N_PORT:-5678}"
: "${N8N_ENCRYPTION_KEY:?set from your secret store}"
: "${DB_POSTGRESDB_HOST:?}" ; : "${DB_POSTGRESDB_DATABASE:?}" ; : "${DB_POSTGRESDB_USER:?}"
setsid nohup n8n start >> "${N8N_LOG:-/var/log/n8n.log}" 2>&1 &
echo "n8n starting; readiness must be proven by a real webhook call, not /healthz"

#!/usr/bin/env bash
# creates .env from .env.example and fills the secrets this server can make up itself; values that
# are already set are kept, so it is safe to run again
set -euo pipefail
cd "$(dirname "$0")"
umask 077
[ -f .env ] || cp .env.example .env
chmod 600 .env
# compose mounts the key file even when publishing is off, and won't start without it
[ -e github-app.pem ] || touch github-app.pem

fill() {
  if grep -q "^$1=." .env; then return; fi
  if grep -q "^$1=" .env; then sed -i "s|^$1=.*|$1=$2|" .env; else echo "$1=$2" >> .env; fi
  echo "set $1"
}

fill DOCKER_GID "$(getent group docker | cut -d: -f3)"
for name in POSTGRES_PASSWORD SESSION_SECRET DEFAULT_TENANT_API_KEY GATEWAY_TOKEN KEY_ENCRYPTION_SECRET; do
  fill "$name" "$(openssl rand -hex 32)"
done

echo "still yours to set in $PWD/.env: TAREBOX_DOMAIN, TAREBOX_PASSWORD_HASH, GEMINI_API_KEY and the GITHUB_APP_* values"

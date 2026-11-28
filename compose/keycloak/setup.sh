#!/usr/bin/env bash
# Prepares this folder to run Keycloak beside TAK Server. Safe to run as often
# as you like.
#   - Creates config/secrets.env with random passwords, if it doesn't exist.
#   - Gives TAK Server the same client secret, in its config/secrets.env.
#   - Sets the address browsers use for Keycloak, from TAK Server's settings.
set -euo pipefail
cd "$(dirname "$0")"

takserver=../takserver/config

# 1. Secrets: created once, never changed.
secrets=config/secrets.env
if [[ -f "$secrets" ]]; then
  echo "Secrets:     keeping existing $secrets"
else
  mkdir -p config
  umask 077
  cat > "$secrets" <<EOF
# Created by setup.sh. Never commit this file.
KC_BOOTSTRAP_ADMIN_PASSWORD=$(openssl rand -hex 16)
TAK_CLIENT_SECRET=$(openssl rand -hex 32)
EOF
  umask 022
  echo "Secrets:     created $secrets"
fi

# 2. TAK Server signs in to Keycloak as the "takserver" client, with this secret.
client_secret=$(grep '^TAK_CLIENT_SECRET=' "$secrets" | cut -d= -f2)
if [[ ! -f "$takserver/secrets.env" ]]; then
  echo "TAK Server:  $takserver/secrets.env not found. Run ../takserver/setup.sh first." >&2
  exit 1
fi
if grep -q '^OAUTH_CLIENT_SECRET=' "$takserver/secrets.env"; then
  sed -i.bak "s/^OAUTH_CLIENT_SECRET=.*/OAUTH_CLIENT_SECRET=$client_secret/" "$takserver/secrets.env"
  rm -f "$takserver/secrets.env.bak"
else
  echo "OAUTH_CLIENT_SECRET=$client_secret" >> "$takserver/secrets.env"
fi
echo "TAK Server:  saved the client secret as OAUTH_CLIENT_SECRET in $takserver/secrets.env"

# 3. Address: the first of TAK Server's SERVER_ADDRESSES. Browsers are sent to
# Keycloak at this address, and back to TAK Server's port 8446 at the same one.
address=$(grep -h '^SERVER_ADDRESSES=' "$takserver/takserver.env" "$takserver/local.env" 2>/dev/null | tail -1 | cut -d= -f2 | awk '{print $1}')
echo "KEYCLOAK_ADDRESS=${address:-localhost}" > .env
echo "Address:     http://${address:-localhost}:8080, from SERVER_ADDRESSES"

echo
echo "Ready. Start Keycloak with:"
echo "  docker compose up -d"

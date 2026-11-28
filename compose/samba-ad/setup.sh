#!/usr/bin/env bash
# Prepares this folder to run a Samba AD domain controller beside TAK Server.
# Safe to run as often as you like.
#   - Creates config/secrets.env with random passwords, if it doesn't exist.
#     AD requires complex passwords, so each mixes upper and lower case,
#     digits and a symbol.
#   - Adds a password for each new user in DIRECTORY_USERS.
#   - Gives TAK Server its service account password, as LDAP_SERVICE_PASSWORD.
set -euo pipefail
cd "$(dirname "$0")"
takserver=../takserver/config
pw() { echo "Tak!$(openssl rand -hex 8)"; }

# 1. Passwords: created once, never changed.
secrets=config/secrets.env
if [[ -f "$secrets" ]]; then
  echo "Passwords:   keeping existing $secrets"
else
  umask 077
  cat > "$secrets" <<EOF
# Created by setup.sh. Never commit this file.
AD_ADMIN_PASSWORD=$(pw)
AD_TAKSERVER_PASSWORD=$(pw)
AD_KEYCLOAK_PASSWORD=$(pw)
EOF
  umask 022
  echo "Passwords:   created $secrets"
fi

# 2. User passwords, one per user in DIRECTORY_USERS.
# local.env, if you have one, overrides domain.env.
users=$(grep -h -E '^DIRECTORY_USERS=' config/domain.env config/local.env 2>/dev/null | tail -1 | cut -d= -f2-)
for user in $users; do
  key="USER_PASS_$(echo "$user" | tr '[:lower:]-' '[:upper:]_')"
  if ! grep -q "^$key=" "$secrets"; then
    echo "$key=$(pw)" >> "$secrets"
    echo "Passwords:   created a password for $user"
  fi
done

# 3. TAK Server reads the domain as the takserver account.
if [[ ! -f "$takserver/secrets.env" ]]; then
  echo "TAK Server:  $takserver/secrets.env not found. Run ../takserver/setup.sh first." >&2
  exit 1
fi
service_pass=$(grep '^AD_TAKSERVER_PASSWORD=' "$secrets" | cut -d= -f2)
if grep -q '^LDAP_SERVICE_PASSWORD=' "$takserver/secrets.env"; then
  sed -i.bak "s/^LDAP_SERVICE_PASSWORD=.*/LDAP_SERVICE_PASSWORD=$service_pass/" "$takserver/secrets.env"
  rm -f "$takserver/secrets.env.bak"
else
  echo "LDAP_SERVICE_PASSWORD=$service_pass" >> "$takserver/secrets.env"
fi
echo "TAK Server:  saved its service account password as LDAP_SERVICE_PASSWORD in $takserver/secrets.env"

echo
echo "Ready. Start the domain controller with:"
echo "  docker compose up -d --build"

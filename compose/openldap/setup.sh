#!/usr/bin/env bash
# Prepares this folder to run OpenLDAP beside TAK Server. Safe to run as often
# as you like.
#   - Creates config/secrets.env with random passwords, if it doesn't exist.
#   - Adds a password for each new user in DIRECTORY_USERS.
#   - Gives TAK Server its service account password, as LDAP_SERVICE_PASSWORD.
set -euo pipefail
cd "$(dirname "$0")"
takserver=../takserver/config

# 1. Passwords: created once, never changed.
secrets=config/secrets.env
if [[ -f "$secrets" ]]; then
  echo "Passwords:   keeping existing $secrets"
else
  umask 077
  cat > "$secrets" <<EOF
# Created by setup.sh. Never commit this file.
LDAP_ADMIN_PASSWORD=$(openssl rand -hex 16)
LDAP_TAKSERVER_PASSWORD=$(openssl rand -hex 16)
LDAP_KEYCLOAK_PASSWORD=$(openssl rand -hex 16)
EOF
  umask 022
  echo "Passwords:   created $secrets"
fi

# 2. User passwords, one per user in DIRECTORY_USERS.
# local.env, if you have one, overrides directory.env.
users=$(grep -h -E '^DIRECTORY_USERS=' config/directory.env config/local.env 2>/dev/null | tail -1 | cut -d= -f2-)
for user in $users; do
  key="USER_PASS_$(echo "$user" | tr '[:lower:]-' '[:upper:]_')"
  if ! grep -q "^$key=" "$secrets"; then
    echo "$key=Tak!$(openssl rand -hex 6)" >> "$secrets"
    echo "Passwords:   created a password for $user"
  fi
done

# 3. TAK Server reads the directory as cn=takserver,ou=Services.
if [[ ! -f "$takserver/secrets.env" ]]; then
  echo "TAK Server:  $takserver/secrets.env not found. Run ../takserver/setup.sh first." >&2
  exit 1
fi
service_pass=$(grep '^LDAP_TAKSERVER_PASSWORD=' "$secrets" | cut -d= -f2)
if grep -q '^LDAP_SERVICE_PASSWORD=' "$takserver/secrets.env"; then
  sed -i.bak "s/^LDAP_SERVICE_PASSWORD=.*/LDAP_SERVICE_PASSWORD=$service_pass/" "$takserver/secrets.env"
  rm -f "$takserver/secrets.env.bak"
else
  echo "LDAP_SERVICE_PASSWORD=$service_pass" >> "$takserver/secrets.env"
fi
echo "TAK Server:  saved its service account password as LDAP_SERVICE_PASSWORD in $takserver/secrets.env"

echo
echo "Ready. Start OpenLDAP with:"
echo "  docker compose up -d --build"

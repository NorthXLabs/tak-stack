#!/usr/bin/env bash
# Copies the domain controller's CA certificate, the public part only, to TAK
# Server and Keycloak, so they can check its certificate over LDAPS. Samba
# creates this CA itself on first start. Restart both afterwards.
set -euo pipefail
cd "$(dirname "$0")"
docker compose exec -T samba-ad cat /var/lib/samba/private/tls/ca.pem > samba-ad-ca.pem
cp samba-ad-ca.pem ../takserver/config/ldap/
cp samba-ad-ca.pem ../keycloak/truststores/
echo "Wrote samba-ad-ca.pem to ../takserver/config/ldap/ and ../keycloak/truststores/."
echo "Restart TAK Server and Keycloak to load it."

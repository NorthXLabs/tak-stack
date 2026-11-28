#!/usr/bin/env bash
# Starts a Samba Active Directory domain controller from configuration. Safe
# on every start.
#   - First start: creates the domain, with our realm and administrator password.
#   - Every start: creates the service accounts, the OU for TAK groups, and any
#     users and group memberships from DIRECTORY_USERS and DIRECTORY_GROUPS that
#     don't exist. Nothing is deleted: after the first start, the domain is the record.
set -euo pipefail
: "${AD_REALM:?}" "${AD_DOMAIN:?}" "${AD_ADMIN_PASSWORD:?}" "${AD_TAKSERVER_PASSWORD:?}" "${AD_KEYCLOAK_PASSWORD:?}"
base=$(echo "$AD_REALM" | tr '[:upper:]' '[:lower:]' | sed 's/^/DC=/; s/\./,DC=/g')

# 1. First start: create the domain. --use-rfc2307 adds the Unix attributes
# some LDAP clients expect.
if [[ ! -f /var/lib/samba/private/sam.ldb ]]; then
  echo "First start: creating the domain $AD_REALM ($AD_DOMAIN)"
  rm -f /etc/samba/smb.conf
  samba-tool domain provision --realm="$AD_REALM" --domain="$AD_DOMAIN" \
    --server-role=dc --dns-backend=SAMBA_INTERNAL --use-rfc2307 \
    --host-name="${AD_HOSTNAME:-dc1}" --adminpass="$AD_ADMIN_PASSWORD" >/dev/null
fi

# AD refuses simple binds over plain LDAP by default, as current Windows
# domain controllers do. Our clients bind over LDAPS on port 636 instead, with
# the certificate Samba creates for itself.
grep -q "tls enabled" /etc/samba/smb.conf ||
  sed -i '/^\[global\]/a \	tls enabled = yes\n\	tls keyfile = tls/key.pem\n\	tls certfile = tls/cert.pem\n\	tls cafile = tls/ca.pem' /etc/samba/smb.conf

user_exists() { samba-tool user show "$1" >/dev/null 2>&1; }
group_exists() { samba-tool group show "$1" >/dev/null 2>&1; }

# 2. Service accounts, which TAK Server and Keycloak use to read the directory.
for svc in takserver keycloak; do
  var="AD_$(echo "$svc" | tr '[:lower:]' '[:upper:]')_PASSWORD"
  if ! user_exists "$svc"; then
    samba-tool user create "$svc" "${!var}" --description="Reads the directory for $svc" >/dev/null
    samba-tool user setexpiry "$svc" --noexpiry >/dev/null
    echo "Service account ready: $svc"
  fi
done

# 3. OUs for TAK's users and groups, so they're easy to tell from AD's own
# accounts in CN=Users, such as Administrator and the service accounts.
for ou in People TAK; do
  ldbsearch -H /var/lib/samba/private/sam.ldb -b "OU=$ou,$base" -s base dn 2>/dev/null | grep -q "^dn:" ||
    samba-tool ou create "OU=$ou,$base" >/dev/null
done

# 4. Users, with first and last names from the callsign, like OpenLDAP's.
numbers=(Zero One Two Three Four Five Six Seven Eight Nine)
for user in ${DIRECTORY_USERS:-}; do
  user_exists "$user" && continue
  key="USER_PASS_$(echo "$user" | tr '[:lower:]-' '[:upper:]_')"
  [[ -n "${!key:-}" ]] || { echo "No password for $user. Run ./setup.sh, then start again."; continue; }
  word=${user%-*}; n=${user##*-}
  samba-tool user create "$user" "${!key}" --userou=OU=People --given-name="${word^}" --surname="${numbers[$n]:-$n}" \
    --mail-address="$user@$(echo "$AD_REALM" | tr '[:upper:]' '[:lower:]')" >/dev/null
  echo "User ready: $user"
done

# 5. Group memberships, as name:group1,group2. Groups go in OU=TAK.
for entry in ${DIRECTORY_GROUPS:-}; do
  user=${entry%%:*}
  for group in $(echo "${entry#*:}" | tr ',' ' '); do
    group_exists "$group" || samba-tool group add "$group" --groupou=OU=TAK >/dev/null
    samba-tool group addmembers "$group" "$user" >/dev/null 2>&1 || true   # already a member
  done
  echo "Groups ready: $user (${entry#*:})"
done

echo "Domain ready: $AD_REALM, $base"
exec samba --foreground --no-process-group

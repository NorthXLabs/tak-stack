#!/usr/bin/env bash
# connect-directory.sh openldap|samba-ad
# Makes Keycloak read users and groups from a directory, read-only. Users then
# sign in to WebTAK with their directory password, and their directory groups
# go in the token, under the same names. Safe to run again: it replaces the
# previous connection.
set -euo pipefail
cd "$(dirname "$0")"
kind=${1:?Usage: ./connect-directory.sh openldap|samba-ad}

case "$kind" in
  openldap)
    secrets=../openldap/config/secrets.env
    pass=$(grep '^LDAP_KEYCLOAK_PASSWORD=' "$secrets" | cut -d= -f2)
    vendor=other; url=ldap://openldap; truststore=never
    users_dn=ou=People,dc=takstack,dc=lab
    bind_dn=cn=keycloak,ou=Services,dc=takstack,dc=lab
    username_attr=uid; rdn_attr=uid; uuid_attr=entryUUID; user_classes="inetOrgPerson, organizationalPerson"
    groups_dn=ou=Groups,dc=takstack,dc=lab; group_classes=groupOfNames
    ;;
  samba-ad)
    secrets=../samba-ad/config/secrets.env
    pass=$(grep '^AD_KEYCLOAK_PASSWORD=' "$secrets" | cut -d= -f2)
    vendor=ad; url=ldaps://dc1.takstack.lab; truststore=always
    users_dn=OU=People,DC=takstack,DC=lab
    bind_dn=CN=keycloak,CN=Users,DC=takstack,DC=lab
    username_attr=sAMAccountName; rdn_attr=cn; uuid_attr=objectGUID; user_classes="person, organizationalPerson, user"
    groups_dn=OU=TAK,DC=takstack,DC=lab; group_classes=group
    ;;
  *) echo "Unknown directory: $kind" >&2; exit 1 ;;
esac

docker compose exec -T keycloak bash -s -- "$kind" "$vendor" "$url" "$users_dn" "$bind_dn" "$pass" \
  "$username_attr" "$rdn_attr" "$uuid_attr" "$user_classes" "$groups_dn" "$group_classes" "$truststore" <<'EOF'
set -euo pipefail
kind=$1 vendor=$2 url=$3 users_dn=$4 bind_dn=$5 pass=$6 username_attr=$7 rdn_attr=$8 uuid_attr=$9
user_classes=${10} groups_dn=${11} group_classes=${12} truststore=${13}
K=/opt/keycloak/bin/kcadm.sh
$K config credentials --server http://localhost:8080 --realm master --user admin --password "$KC_BOOTSTRAP_ADMIN_PASSWORD" >/dev/null
realm_id=$($K get realms/tak --fields id --format csv --noquotes)

# Keycloak caches directory users, groups included, until told otherwise. A
# 60-second lifespan matches TAK Server's own lookup interval.
# Replace any earlier directory connection.
for id in $($K get components -r tak -q type=org.keycloak.storage.UserStorageProvider --fields id --format csv --noquotes); do
  $K delete components/$id -r tak
done

# The parent group for groups read from the directory, so they don't clash
# with groups made in Keycloak. Tokens carry the group name alone.
$K get groups -r tak -q search=directory --fields name --format csv --noquotes | grep -qx directory ||
  $K create groups -r tak -s name=directory >/dev/null

ldap_id=$($K create components -r tak -i -s name="$kind" -s providerId=ldap \
  -s providerType=org.keycloak.storage.UserStorageProvider -s parentId="$realm_id" \
  -s 'config.enabled=["true"]' -s 'config.priority=["0"]' \
  -s "config.vendor=[\"$vendor\"]" -s 'config.editMode=["READ_ONLY"]' \
  -s "config.connectionUrl=[\"$url\"]" -s "config.usersDn=[\"$users_dn\"]" \
  -s 'config.authType=["simple"]' -s "config.bindDn=[\"$bind_dn\"]" -s "config.bindCredential=[\"$pass\"]" \
  -s "config.usernameLDAPAttribute=[\"$username_attr\"]" -s "config.rdnLDAPAttribute=[\"$rdn_attr\"]" \
  -s "config.uuidLDAPAttribute=[\"$uuid_attr\"]" -s "config.userObjectClasses=[\"$user_classes\"]" \
  -s 'config.searchScope=["2"]' -s 'config.importEnabled=["true"]' -s 'config.syncRegistrations=["false"]' \
  -s 'config.pagination=["true"]' -s 'config.trustEmail=["true"]' -s "config.useTruststoreSpi=[\"$truststore\"]" \
  -s 'config.cachePolicy=["MAX_LIFESPAN"]' -s 'config.maxLifespan=["60000"]')

$K create components -r tak -s name=groups -s providerId=group-ldap-mapper \
  -s providerType=org.keycloak.storage.ldap.mappers.LDAPStorageMapper -s parentId="$ldap_id" \
  -s "config.\"groups.dn\"=[\"$groups_dn\"]" -s 'config."group.name.ldap.attribute"=["cn"]' \
  -s "config.\"group.object.classes\"=[\"$group_classes\"]" -s 'config."membership.ldap.attribute"=["member"]' \
  -s 'config."membership.attribute.type"=["DN"]' -s 'config."membership.user.ldap.attribute"=["'"$rdn_attr"'"]' \
  -s 'config.mode=["READ_ONLY"]' -s 'config."user.roles.retrieve.strategy"=["LOAD_GROUPS_BY_MEMBER_ATTRIBUTE"]' \
  -s 'config."groups.path"=["/directory"]' -s 'config."preserve.group.inheritance"=["false"]' \
  -s 'config."ignore.missing.groups"=["false"]' -s 'config."drop.non.existing.groups.during.sync"=["false"]' >/dev/null

$K create user-storage/$ldap_id/sync?action=triggerFullSync -r tak >/dev/null 2>&1 || true
echo "Keycloak reads users and groups from $kind ($url):"
$K get users -r tak -q "q=" --fields username,federationLink --format csv --noquotes | grep -v ",$" | cut -d, -f1 | sed 's/^/  /'
EOF

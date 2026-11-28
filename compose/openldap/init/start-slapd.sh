#!/usr/bin/env bash
# Starts OpenLDAP with settings from configuration. Safe on every start.
#   - First start: runs Debian's slapd setup for our domain and admin password,
#     and turns on memberOf (TAK Server reads groups from it) and password
#     policy (how an account is locked).
#   - Every start: creates the service accounts, and any users and group
#     memberships from DIRECTORY_USERS and DIRECTORY_GROUPS that don't exist.
#     Nothing is deleted: after the first start, the directory is the record.
set -euo pipefail
: "${LDAP_DOMAIN:?}" "${LDAP_ADMIN_PASSWORD:?}" "${LDAP_TAKSERVER_PASSWORD:?}" "${LDAP_KEYCLOAK_PASSWORD:?}"

base=$(echo "$LDAP_DOMAIN" | sed 's/^/dc=/; s/\./,dc=/g')
admin="cn=admin,$base"
marker=/var/lib/ldap/.tak-stack-configured
as_admin=(-x -H ldapi:/// -D "$admin" -w "$LDAP_ADMIN_PASSWORD")
as_root=(-Q -Y EXTERNAL -H ldapi:///)

# 1. First start: Debian's own setup, with our domain and admin password.
first=false
if [[ ! -f $marker ]]; then
  first=true
  echo "First start: creating the directory for $base"
  debconf-set-selections <<EOF
slapd slapd/no_configuration boolean false
slapd slapd/domain string $LDAP_DOMAIN
slapd shared/organization string ${LDAP_ORGANIZATION:-TAKStack}
slapd slapd/password1 password $LDAP_ADMIN_PASSWORD
slapd slapd/password2 password $LDAP_ADMIN_PASSWORD
slapd slapd/purge_database boolean true
slapd slapd/move_old_database boolean true
EOF
  dpkg-reconfigure -f noninteractive slapd >/dev/null 2>&1
fi

# Start in the background while we set things up. slapd keeps its socket and
# process ID in /run/slapd, which a container doesn't have.
install -d -o openldap -g openldap /run/slapd
slapd -h "ldap:/// ldapi:///" -u openldap -g openldap
for i in $(seq 1 30); do ldapsearch "${as_root[@]}" -b cn=config -s base dn >/dev/null 2>&1 && break; sleep 1; done

if $first; then
  # memberOf: each member's entry lists its groups, kept up to date.
  # refint: removing a user also removes them from their groups.
  # ppolicy: locking an account (pwdAccountLockedTime) refuses its sign-ins.
  ldapmodify "${as_root[@]}" >/dev/null <<EOF
dn: cn=module{0},cn=config
changetype: modify
add: olcModuleLoad
olcModuleLoad: memberof
olcModuleLoad: refint
olcModuleLoad: ppolicy
EOF
  ldapadd "${as_root[@]}" >/dev/null <<EOF
dn: olcOverlay=memberof,olcDatabase={1}mdb,cn=config
objectClass: olcOverlayConfig
objectClass: olcMemberOf
olcOverlay: memberof
olcMemberOfRefInt: TRUE
olcMemberOfGroupOC: groupOfNames
olcMemberOfMemberAD: member
olcMemberOfMemberOfAD: memberOf

dn: olcOverlay=refint,olcDatabase={1}mdb,cn=config
objectClass: olcOverlayConfig
objectClass: olcRefintConfig
olcOverlay: refint
olcRefintAttribute: memberof member

dn: olcOverlay=ppolicy,olcDatabase={1}mdb,cn=config
objectClass: olcOverlayConfig
objectClass: olcPPolicyConfig
olcOverlay: ppolicy
olcPPolicyDefault: cn=default,ou=Policies,$base
EOF
  ldapadd "${as_admin[@]}" >/dev/null <<EOF
dn: ou=People,$base
objectClass: organizationalUnit
ou: People

dn: ou=Groups,$base
objectClass: organizationalUnit
ou: Groups

dn: ou=Services,$base
objectClass: organizationalUnit
ou: Services

dn: ou=Policies,$base
objectClass: organizationalUnit
ou: Policies

dn: cn=default,ou=Policies,$base
objectClass: organizationalRole
objectClass: pwdPolicy
cn: default
pwdAttribute: userPassword
pwdLockout: TRUE
EOF
fi

exists() { ldapsearch "${as_admin[@]}" -b "$1" -s base dn >/dev/null 2>&1; }

# 2. Service accounts, which TAK Server and Keycloak use to read the directory.
for svc in takserver keycloak; do
  var="LDAP_$(echo "$svc" | tr '[:lower:]' '[:upper:]')_PASSWORD"
  dn="cn=$svc,ou=Services,$base"
  if ! exists "$dn"; then
    ldapadd "${as_admin[@]}" >/dev/null <<EOF
dn: $dn
objectClass: organizationalRole
objectClass: simpleSecurityObject
cn: $svc
userPassword: $(slappasswd -s "${!var}")
EOF
    echo "Service account ready: $svc"
  fi
done

# 3. Users. First name from the callsign word, last name "One", "Two" and so on.
numbers=(Zero One Two Three Four Five Six Seven Eight Nine)
for user in ${DIRECTORY_USERS:-}; do
  dn="uid=$user,ou=People,$base"
  exists "$dn" && continue
  key="USER_PASS_$(echo "$user" | tr '[:lower:]-' '[:upper:]_')"
  [[ -n "${!key:-}" ]] || { echo "No password for $user. Run ./setup.sh, then start again."; continue; }
  word=${user%-*}; n=${user##*-}
  ldapadd "${as_admin[@]}" >/dev/null <<EOF
dn: $dn
objectClass: inetOrgPerson
uid: $user
cn: ${word^} ${numbers[$n]:-$n}
givenName: ${word^}
sn: ${numbers[$n]:-$n}
mail: $user@$LDAP_DOMAIN
userPassword: $(slappasswd -s "${!key}")
EOF
  echo "User ready: $user"
done

# 4. Group memberships, as name:group1,group2. A group is created with its
# first member, because an LDAP group can't be empty.
for entry in ${DIRECTORY_GROUPS:-}; do
  user=${entry%%:*}; member="uid=$user,ou=People,$base"
  for group in $(echo "${entry#*:}" | tr ',' ' '); do
    gdn="cn=$group,ou=Groups,$base"
    if ! exists "$gdn"; then
      printf 'dn: %s\nobjectClass: groupOfNames\ncn: %s\nmember: %s\n' "$gdn" "$group" "$member" |
        ldapadd "${as_admin[@]}" >/dev/null
    else
      printf 'dn: %s\nchangetype: modify\nadd: member\nmember: %s\n' "$gdn" "$member" |
        ldapmodify "${as_admin[@]}" >/dev/null 2>&1 || true   # already a member
    fi
  done
  echo "Groups ready: $user (${entry#*:})"
done

touch "$marker"
echo "Directory ready: $base"

# 5. Run in the foreground, logging connections, binds and searches.
kill "$(cat /run/slapd/slapd.pid)"; while [[ -f /run/slapd/slapd.pid ]]; do sleep 0.5; done
exec slapd -h "ldap:/// ldapi:///" -u openldap -g openldap -d stats

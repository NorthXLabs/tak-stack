# OpenLDAP beside TAK Server

Runs OpenLDAP, a directory of users and groups, on TAK Server's Docker network. TAK Server checks password sign-ins against it, including ATAK enrollment, and reads each user's groups from it. Keycloak can read the same directory, so one account works in ATAK and WebTAK.

This is the `DS` style in TAK Server's settings. For Active Directory, see [`../samba-ad`](../samba-ad).

## Requirements

- TAK Server from [`../takserver`](../takserver), running, so its Docker network exists.

## Quick start

```sh
./setup.sh
docker compose up -d --build
```

Then, in `../takserver/config/takserver.env`, set:

```sh
LDAP_URL=ldap://openldap/
LDAP_USERSTRING=uid={username},ou=People,dc=takstack,dc=lab
LDAP_STYLE=DS
LDAP_SERVICE_ACCOUNT=cn=takserver,ou=Services,dc=takstack,dc=lab
LDAP_GROUP_BASE=ou=Groups
LDAP_GROUP_CLASS=groupOfNames
```

and restart TAK Server with `docker compose up -d` in `../takserver`. For Keycloak, run `./connect-directory.sh openldap` in `../keycloak`.

## What's in the directory

| Entry | What it's for |
|---|---|
| `ou=People` | Users, as `uid=<name>`, with names and an email address |
| `ou=Groups` | Groups, as `groupOfNames`. Each member's entry lists them in `memberOf`, which TAK Server reads |
| `ou=Services` | `cn=takserver` and `cn=keycloak`, the accounts they read the directory with |
| `cn=default,ou=Policies` | The password policy, which lets you lock an account |

On first start, `init/start-slapd.sh` runs Debian's own `slapd` setup for `LDAP_DOMAIN`, and turns on three OpenLDAP overlays:

- `memberof`, so each user's entry lists their groups
- `refint`, so deleting a user removes them from their groups
- `ppolicy`, so an account can be locked

On every start, it creates any users and memberships from `DIRECTORY_USERS` and `DIRECTORY_GROUPS` in `config/directory.env` that don't exist yet. Nothing is deleted. After that, the directory is the record.

## Managing users

Run LDAP tools inside the container, as the directory's admin. For example, to move `hotel-1` from `blue` to `maritime`:

```sh
docker compose exec -T openldap bash -c 'ldapmodify -x -H ldap://localhost -D cn=admin,dc=takstack,dc=lab -w "$LDAP_ADMIN_PASSWORD"' <<'EOF'
dn: cn=blue,ou=Groups,dc=takstack,dc=lab
changetype: modify
delete: member
member: uid=hotel-1,ou=People,dc=takstack,dc=lab

dn: cn=maritime,ou=Groups,dc=takstack,dc=lab
changetype: modify
add: member
member: uid=hotel-1,ou=People,dc=takstack,dc=lab
EOF
```

To lock an account, set `pwdAccountLockedTime: 000001010000Z` on it. To unlock it, delete that attribute.

An LDAP group can't be empty, so a group's last member can't be removed.

## Not for production as it is

TAK Server and Keycloak reach the directory over plain LDAP on the Docker network, and anyone on that network can read it without signing in, as Debian's default allows. Port 389 is also published on this computer only (127.0.0.1), for a Kubernetes cluster running here, such as [`kubernetes/takserver-cluster`](../../kubernetes/takserver-cluster); other computers can't reach it. A production directory needs LDAPS and access rules. That isn't tested here.

## Useful commands

```sh
docker compose logs -f openldap   # connections, sign-ins and searches
docker compose down               # stop, keeping the directory
docker compose down -v            # stop and delete everything, including users
```

Tested with OpenLDAP 2.6.10 from Debian 13 and TAK Server 5.8-RELEASE-92.

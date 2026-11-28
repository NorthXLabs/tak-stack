# Samba Active Directory beside TAK Server

Runs an Active Directory domain controller from Samba, on TAK Server's Docker network, for testing the `AD` style of TAK Server's directory settings without Windows. Samba speaks AD's protocols: in our tests it refused simple sign-ins over plain LDAP as current Windows domain controllers do, and accepted `TAKSTACK\user` over LDAPS, with `sAMAccountName`, `memberOf` and `userAccountControl` as AD has them.

For a real deployment, use Windows Server Active Directory, or a managed AD service from your cloud provider. The settings below are the same.

## Requirements

- TAK Server from [`../takserver`](../takserver), running, so its Docker network exists.

## Quick start

```sh
./setup.sh
docker compose up -d --build
./share-ca.sh
```

`share-ca.sh` copies the domain controller's CA certificate to `../takserver/config/ldap/` and `../keycloak/truststores/`, so they can check its certificate over LDAPS. Then, in `../takserver/config/takserver.env`, set:

```sh
LDAP_URL=ldaps://dc1.takstack.lab/DC=takstack,DC=lab
LDAP_USERSTRING=TAKSTACK\{username}
LDAP_STYLE=AD
LDAP_SERVICE_ACCOUNT=CN=takserver,CN=Users,DC=takstack,DC=lab
LDAP_GROUP_BASE=OU=TAK
LDAP_GROUP_CLASS=group
```

and restart TAK Server and Keycloak. For Keycloak, run `./connect-directory.sh samba-ad` in `../keycloak`.

TAK Server uses one directory at a time, and both this folder's `setup.sh` and OpenLDAP's write TAK Server's `LDAP_SERVICE_PASSWORD`. Run `setup.sh` in the folder of the directory you're switching to.

## What's in the domain

| Entry | What it's for |
|---|---|
| `OU=People` | Users, signing in as `TAKSTACK\<name>` |
| `OU=TAK` | TAK's groups, as AD security groups |
| `CN=Users` | AD's own accounts, plus `takserver` and `keycloak`, the accounts they read the domain with |

Keeping TAK users in their own OU stops Keycloak importing `Administrator`, `Guest` and AD's other built-in accounts.

On every start, `init/start-samba.sh` creates any users and memberships from `DIRECTORY_USERS` and `DIRECTORY_GROUPS` in `config/domain.env` that don't exist yet. Nothing is deleted. After that, the domain is the record.

## Managing users

Use `samba-tool` inside the container:

```sh
docker compose exec samba-ad samba-tool group removemembers blue hotel-1
docker compose exec samba-ad samba-tool group addmembers maritime hotel-1
docker compose exec samba-ad samba-tool user disable hotel-1
docker compose exec samba-ad samba-tool user enable hotel-1
```

## Not for production as it is

The domain controller uses the certificate Samba creates for itself, named `DC1.takstack.lab`, which is why clients connect to that name. A real domain controller has a certificate from your own CA.

## Useful commands

```sh
docker compose logs -f samba-ad   # the domain controller's log
docker compose down               # stop, keeping the domain
docker compose down -v            # stop and delete everything, including users
```

Tested with Samba 4.22.11 from Debian 13 and TAK Server 5.8-RELEASE-92.

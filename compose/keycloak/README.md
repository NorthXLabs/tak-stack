# Keycloak beside TAK Server

Runs [Keycloak](https://www.keycloak.org), an OpenID Connect identity provider, on TAK Server's Docker network. Users then sign in to WebTAK through Keycloak, and get their TAK groups from Keycloak groups.

## Requirements

- TAK Server from [`../takserver`](../takserver), running, so its Docker network exists.
- Port 8080 free on this computer.

## Quick start

```sh
./setup.sh
docker compose up -d
```

Then, in `../takserver/config/takserver.env`, set:

```sh
OAUTH_PROVIDER=http://keycloak:8080/realms/tak
```

and restart TAK Server with `docker compose up -d` in `../takserver`.

## What `setup.sh` does

| Step | Why |
|---|---|
| Creates `config/secrets.env`: Keycloak's admin password and a client secret | Nothing is left at a default |
| Copies the client secret to `../takserver/config/secrets.env`, as `OAUTH_CLIENT_SECRET` | TAK Server uses it to swap sign-in codes for tokens |
| Writes `KEYCLOAK_ADDRESS` to `.env`, from the first of TAK Server's `SERVER_ADDRESSES` | Browsers are sent to Keycloak, and back to TAK Server, at this address |

## The `tak` realm

On first start, Keycloak creates the `tak` realm from [`realm/tak-realm.json`](realm/tak-realm.json), with:

- the `takserver` client, which may only send browsers back to `https://<address>:8446/login/redirect`
- a `groups` claim in each token, with group names, not paths
- the groups `blue`, `maritime` and `tak-admins`

The import only runs while the realm doesn't exist. After that, Keycloak keeps everything in the `keycloak-data` volume, and changes are made in its admin console at `http://localhost:8080`. Sign in as `admin`, with `KC_BOOTSTRAP_ADMIN_PASSWORD` from `config/secrets.env`.

## Users from a directory

`./connect-directory.sh openldap` or `./connect-directory.sh samba-ad` makes Keycloak read users and groups from that directory, read-only. Users sign in with their directory password, and their directory groups go in the token under the same names. The directory's groups appear in Keycloak under a `directory` parent group, so they don't clash with groups made in Keycloak.

Keycloak caches directory users, groups included. With its default cache, group changes in the directory didn't reach Keycloak in our tests, even for new sign-ins over the next several minutes. The script sets a 60-second cache lifespan, after which changes reach a signed-in user when their token is renewed.

For AD over LDAPS, `share-ca.sh` in `../samba-ad` puts the domain controller's CA in `truststores/`. Restart Keycloak to load it.

## Addresses

TAK Server reaches Keycloak as `keycloak`, on the Docker network. Browsers reach it at `KEYCLOAK_ADDRESS`. With `KC_HOSTNAME_BACKCHANNEL_DYNAMIC`, Keycloak gives browsers links at `KEYCLOAK_ADDRESS`, and gives TAK Server its token and key addresses at `keycloak`.

## Not for production as it is

Keycloak runs in development mode: plain HTTP and a built-in database. That's fine on one computer, where browsers reach it as `localhost`. From other devices, passwords would cross the network unencrypted. A production Keycloak needs HTTPS, a proper database and `start` instead of `start-dev`, and that setup isn't tested here.

## Useful commands

```sh
docker compose logs -f keycloak   # Keycloak's log
docker compose down               # stop, keeping users and settings
docker compose down -v            # stop and delete everything, including users
```

Tested with Keycloak 26.8.2 and TAK Server 5.8-RELEASE-92.

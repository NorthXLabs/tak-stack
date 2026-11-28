# TAK Server in Docker Compose

Runs TAK Server, its database and certificate setup on one machine, driven by configuration files.

## Choose your images

| Option | You need | Architectures |
|---|---|---|
| **1. Build from the tak.gov release** (recommended) | A tak.gov account and the `takserver-docker-hardened` zip | Intel and ARM |
| **2. Use the Docker Hub images** | Nothing extra | Intel only. ARM machines run them under emulation |

## Quick start: option 1

1. Download `takserver-docker-hardened-<version>.zip` from tak.gov.
2. Unzip it, and copy its contents into `release/`, so that you have `release/docker` and `release/tak`.
3. Run the setup script, then start everything:

```sh
./setup.sh
docker compose up -d --build
```

## Quick start: option 2

With no release in `release/`, `setup.sh` picks the Docker Hub version for you.

```sh
./setup.sh
docker compose -f compose.yaml -f compose.dockerhub.yaml up -d
```

## How it works

| File | What it holds | Safe to commit |
|---|---|---|
| `config/takserver.env` | Certificate authority details, users and database settings | Yes |
| `config/secrets.env` | Passwords, created by `setup.sh` | No |
| `config/local.env` | Optional. Your own settings, which override `takserver.env`. Git ignores it | No |
| `.env` | The TAK Server version, written by `setup.sh` from your release | No |
| `init/` | Start-up scripts mounted into the containers | Yes |

Every start runs the same steps:

1. `tak-certs` creates any certificates that don't exist yet, then exits.
2. `tak-database` creates its database if needed, then starts.
3. `takserver` builds `CoreConfig.xml` from your settings, starts, and registers the admin certificate.

Each step only does what's missing, so restarts are safe. To add a user, add a name to `CLIENT_CERTS` and run `docker compose up -d` again.

## Connecting devices

1. In `config/takserver.env`, list every address devices use to reach the server in `SERVER_ADDRESSES`, and each user in `USERS`.
2. Run `./setup.sh` to create any new passwords, then `docker compose up -d`.
3. Build an enrollment package:

```sh
./make-datapackage.sh 192.168.1.50
```

4. Import `datapackages/enroll-192.168.1.50.zip` in ATAK. Each person signs in with their own username and password from `config/secrets.env`, and ATAK requests its own certificate.

The package holds only the server address and the CA certificates, so you can share it with the whole team.

### Certificates made in advance

`CLIENT_CERTS` lists certificates the server makes ahead of time, for devices that can't reach port 8446 and for services such as data feeds. Names don't need to be in `USERS`.

- Each certificate is a `.p12` with the private key inside, protected by the shared `CLIENT_CERT_PASS`. It lasts 2 years, where enrolled certificates last 1.
- For ATAK, build a package with `./make-datapackage.sh --with-cert <name> <address>`. It holds the private key and password, so share it only with that device.
- For anything else, copy `/opt/tak/certs/files/<name>.p12` out of the container.
- Removing a name stops new certificates being made, but doesn't revoke the existing one. Use `REVOKE` for that.

## Locking a device out

Two ways, and they do different things:

| | Admin console: **Client Certificates → Revoke** | `REVOKE=<name>` in `config/takserver.env` |
|---|---|---|
| Takes effect | Immediately: the device is disconnected and refused | On `docker compose up -d` |
| Enrolled certificates | The one you pick | Every one issued to that name |
| Certificates made in advance | Not listed in the console | Revoked |
| Can the user enroll again? | Yes, with their password | No: the user is deleted |

To lock someone out for good, use `REVOKE`. To let them back in, remove the name and run `docker compose up -d`. They enroll again for a new certificate. A name in both `REVOKE` and `CLIENT_CERTS` gets a new certificate made in advance once you remove it from `REVOKE`. If they use [CloudTAK](../cloudtak), also run `../cloudtak/forget-certificate.sh <name>`.

Revoked certificates are refused in two places. The server checks enrolled certificates against its database on every connection, and every certificate against the revocation lists. The lists are rebuilt on each start.

## Groups

`USER_GROUPS` puts names into groups, for example `USER_GROUPS=alpha-1:blue bravo-1:blue charlie-1:red`. Through the server, devices only share with devices in a group they have in common. Names with no group share in the default group, `__ANON__`. Changes apply on `docker compose up -d`, when devices reconnect.

Groups only apply to traffic through the server. Devices on the same network still share over the mesh unless you turn it off in ATAK.

## Federation

Federation shares data with another TAK Server, which keeps its own users and certificate authority. Its users can't connect to your server directly.

1. Exchange CAs. `./share-ca.sh` writes yours to a `.pem` file. Put your partner's file in `config/federation/`.
2. In `config/takserver.env`, set `FEDERATION=true`. On one side only, set `FEDERATE_WITH` to the other server's `address:9001`.
3. Choose what crosses: `FEDERATION_SHARE` is the groups your partner receives, and `FEDERATION_RECEIVE` is the groups their data joins here. Both default to `__ANON__`, so everything crosses.
4. Run `docker compose up -d`, and open port 9001 to your partner.

The groups apply when a partner first connects, and are saved with it in `CoreConfig.xml`. Because this setup rebuilds `CoreConfig.xml` on every start, changes apply on the next restart.

To federate through [Federation Hub](../fedhub) instead, put the hub's CA in `config/federation/` and set `FEDERATE_WITH` to the hub's `address:9102`.

To try it on one computer, `./setup.sh --instance b` creates a second, separate server in `config-b/`, with its own CA, no users, certificates or groups of its own yet, and host ports 18089, 18443, 18446 and 19001. Start it with `docker compose --env-file config-b/compose.env up -d`, and point the first one at it with `FEDERATE_WITH=host.docker.internal:19001`.

## Users from a directory

TAK Server can check password sign-ins, including ATAK enrollment, against a directory, and take each user's groups from it: [OpenLDAP](../openldap) or Active Directory ([Samba](../samba-ad) for testing). Set `LDAP_URL` and the settings that go with it in `config/takserver.env`, run `setup.sh` in the directory's folder for the service account password, and run `docker compose up -d`.

| Setting | OpenLDAP (`DS`) | Active Directory (`AD`) |
|---|---|---|
| `LDAP_URL` | `ldap://openldap/` | `ldaps://dc1.takstack.lab/DC=takstack,DC=lab` |
| `LDAP_USERSTRING` | `uid={username},ou=People,dc=takstack,dc=lab` | `TAKSTACK\{username}` |
| `LDAP_STYLE` | `DS` | `AD` |
| `LDAP_SERVICE_ACCOUNT` | `cn=takserver,ou=Services,dc=takstack,dc=lab` | `CN=takserver,CN=Users,DC=takstack,DC=lab` |
| `LDAP_GROUP_BASE` | `ou=Groups` | `OU=TAK` |
| `LDAP_GROUP_CLASS` | `groupOfNames` | `group` |

Optional: `LDAP_UPDATE_INTERVAL`, how often connected users' groups are looked up again, in seconds (default 60), and `LDAP_ADMIN_GROUP`, a directory group whose members get the admin role. For `ldaps://`, put the directory's CA certificate in `config/ldap/`.

What we found testing with TAK Server 5.8:

- Password sign-ins only check the directory. Users who are only in `USERS` can no longer sign in with a password, though their certificates keep working.
- A group change in the directory reached a connected ATAK device within about 90 seconds.
- Locking or disabling an account stops sign-ins, but an enrolled device stays connected with its groups. Revoke its certificate.
- Removing a user from every group didn't change a connected device's groups: it kept its last ones.

## Signing in with an identity provider

TAK Server can take browser sign-ins, usernames and groups from an OpenID Connect provider, such as [Keycloak](../keycloak). Users from `USERS` keep working alongside.

1. Set `OAUTH_PROVIDER` in `config/takserver.env` to the provider's realm address as TAK Server reaches it. For Keycloak beside this server: `http://keycloak:8080/realms/tak`.
2. Put the client secret in `config/secrets.env` as `OAUTH_CLIENT_SECRET`. `setup.sh` in `../keycloak` does this for you.
3. Run `docker compose up -d`.

WebTAK's sign-in page on port 8446 then has a link to the provider. TAK Server reads the username from the `preferred_username` claim and the groups from the `groups` claim.

| Setting | What it does |
|---|---|
| `OAUTH_NAME` | The name on the sign-in link. Default `Keycloak` |
| `OAUTH_CLIENT_ID` | TAK Server's client ID in the provider. Default `takserver` |
| `OAUTH_ADMIN_GROUP` | Members of this provider group get the admin role, with no client certificate |
| `OAUTH_CERT_GROUPS` | `true`: certificates enrolled with a provider token take their groups from it |

What we found testing with TAK Server 5.8 and Keycloak 26.8:

- TAK Server accepts any token signed by the realm, whichever client it was issued to. Keep a realm for TAK users only.
- Group changes reach a signed-in user when their token is renewed. Disabling a user stops new sign-ins, but didn't end an open session.
- ATAK enrolls with a password, which TAK Server checks against its own users, so ATAK users stay in `USERS`.
- With `OAUTH_CERT_GROUPS=true`, the token stored at enrollment is used even after it expires. Changing or disabling the user in the provider doesn't reach the certificate: revoke it.

## Rotating the certificate authorities

`./rotate-ca.sh` replaces the CAs in stages, so devices keep working while they move over. Each step restarts the server, and devices reconnected within two to three minutes in our tests.

```sh
./rotate-ca.sh status         # each CA and when it expires
./rotate-ca.sh intermediate   # new intermediate CA, signed by the same root
./rotate-ca.sh root           # new root and intermediate. Change CA_NAME first
./rotate-ca.sh retire         # stop trusting the old ones
```

1. Run `intermediate` or `root`. The old CA stays trusted, and the server keeps its current certificate, so connected devices carry on. The admin certificate and any `CLIENT_CERTS` are reissued by the new CA. The old files go to `superseded/`.
2. Build a new package with `./make-datapackage.sh <address>`. It trusts the old and new CAs.
3. On each device, remove the server connection, then import the new package and sign in. ATAK only applies a package's truststore to a new connection, and it needs the new intermediate in its truststore before the server switches. Import `admin.p12` in your browser again, and rebuild any `--with-cert` packages.
4. Run `retire`. The server gets a certificate from the new CA, and anything still using an old certificate is refused. Retiring an intermediate also revokes it in the root's revocation list.

## Testing with Android emulators

You can test with ATAK in Android Studio's emulators, as long as you allow for a few emulator quirks.

- **Server address:** an emulator reaches the computer it runs on at `10.0.2.2`. Add it to `SERVER_ADDRESSES`, for example `SERVER_ADDRESSES=localhost 10.0.2.2`, then run `docker compose up -d` to reissue the server certificate. Build the package for that address with `./make-datapackage.sh 10.0.2.2`.
- **Copying the package:** `adb push datapackages/enroll-10.0.2.2.zip /sdcard/Download/`
- **Apple Silicon Macs:** ATAK won't open until you create an empty file at `/sdcard/atak/opengl.broken`. Run `adb shell 'mkdir -p /sdcard/atak && touch /sdcard/atak/opengl.broken'`, then start ATAK.
- **One device per emulator:** create each emulator new, rather than duplicating one. Duplicates share a device ID, so they never see each other on the map.
- **Use more than one emulator:** `adb devices` lists them, and `adb -s <name>` targets one.

## Useful commands

```sh
docker compose ps                        # status and health
docker compose logs -f takserver         # follow the server log
docker compose cp takserver:/opt/tak/certs/files/admin.p12 .   # copy a certificate out
docker compose down                      # stop, keeping data and certificates
docker compose down -v                   # stop and delete everything, including your CA
./rotate-ca.sh status                    # each CA and when it expires
./share-ca.sh                            # write this server's CA to a file, for federation
```

## Fixes this setup applies

The release works as shipped on the day it's built, but some parts have aged. This setup works around them without changing the release files:

- **Base image:** the server image pins a base image whose OpenSSL is too old for current security updates, so the build uses the current Java 17 base image.
- **Health checks:** the images' checks also verify file checksums, which fail on current base images. These checks test the services instead.
- **Database:** the Docker Hub database image ships with an empty data folder, so the database is created on first start.
- **Admin certificate:** registration waits for the server to finish starting, instead of a fixed delay.
- **Truststores:** client certificates are signed by the intermediate CA, so both the server and the packages use `truststore-active`, which holds the root and the intermediate, plus the old ones during a rotation. Upstream's default `truststore-root` makes enrolled devices fail to connect.
- **Revocation:** upstream ships with revocation checks off. This setup turns on `x509checkRevocation`, gives the server a revocation list for each CA, and points the console's Revoke button at the intermediate CA. The web ports read only the first list, so the first entry holds all of them.
- **Server addresses:** upstream's server certificate names only `takserver`. ATAK checks the certificate against the address it dialled, so the certificate names every address in `SERVER_ADDRESSES`.

On restart, the database log shows "Database 'cot' already exists" and "Aborting". That's an upstream setup step skipping itself, and it's harmless.

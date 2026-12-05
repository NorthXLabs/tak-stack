#!/usr/bin/env bash
# Prepares this folder to run the TAK Server from compose/takserver as a
# cluster. Safe to run as often as you like.
set -euo pipefail
cd "$(dirname "$0")"
TS=../takserver

[[ -f $TS/.env && -f $TS/config/secrets.env ]] || { echo "Set up and start compose/takserver first." >&2; exit 1; }
version=$(grep '^TAK_VERSION=' $TS/.env | cut -d= -f2)
docker image inspect "tak-stack/takserver:$version" >/dev/null 2>&1 ||
  { echo "No tak-stack/takserver:$version image. Start compose/takserver once, so it gets built." >&2; exit 1; }
docker volume inspect takserver_tak-certs takserver_tak-db >/dev/null 2>&1 ||
  { echo "compose/takserver hasn't created its certificates and database yet. Start it once." >&2; exit 1; }

# Cluster mode takes its users from a directory.
ldap=$(cat $TS/config/takserver.env $TS/config/local.env 2>/dev/null | grep '^LDAP_URL=' | tail -1 | cut -d= -f2-)
[[ -n "$ldap" ]] || { echo "Set LDAP_URL in $TS/config/local.env first: the cluster takes users from a directory (see compose/openldap)." >&2; exit 1; }

echo "TAK_VERSION=$version" > .env
echo "Release:     TAK Server $version, from compose/takserver"
echo "Directory:   $ldap"
echo
echo "Ready. Stop the single server, then start the cluster:"
echo "  (cd $TS && docker compose stop takserver tak-database)"
echo "  docker compose up -d --build"

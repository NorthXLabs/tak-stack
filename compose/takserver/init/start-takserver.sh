#!/usr/bin/env bash
# Starts TAK Server with settings from configuration, registers the admin
# certificate, then applies users, groups and revocations. Safe on every start.
set -euo pipefail
: "${POSTGRES_PASSWORD:?}" "${TAKSERVER_CERT_PASS:?}" "${CA_PASS:?}" "${ADMIN_CERT_NAME:?}"

# Build CoreConfig.xml from configuration (shared with compose/takserver-cluster).
source /init/build-coreconfig.sh

/opt/tak/configureInDocker.sh init &
server=$!

echo "Waiting for TAK Server to start before registering the admin certificate"
for attempt in $(seq 1 60); do
  if java -jar utils/UserManager.jar certmod -A "certs/files/${ADMIN_CERT_NAME}.pem" >/dev/null 2>&1; then
    echo "Admin certificate registered: ${ADMIN_CERT_NAME}"
    break
  fi
  sleep 10
done

is_revoked_name() { [[ " ${REVOKE:-} " == *" $1 "* ]]; }

# Group options for a name, from USER_GROUPS (for example alpha-1:blue,red).
group_args() {
  local entry
  for entry in ${USER_GROUPS:-}; do
    if [[ "${entry%%:*}" == "$1" ]]; then
      local g
      for g in $(echo "${entry#*:}" | tr ',' ' '); do printf -- '-g\n%s\n' "$g"; done
    fi
  done
}

# Create or update each enrolling user, with their groups. Safe on every start.
for user in ${USERS:-}; do
  if is_revoked_name "$user"; then continue; fi
  key="USER_PASS_$(echo "$user" | tr '[:lower:]-' '[:upper:]_')"
  if [[ -z "${!key:-}" ]]; then
    echo "No password for $user. Run ./setup.sh, then start again."
    continue
  fi
  mapfile -t groups < <(group_args "$user")
  if java -jar utils/UserManager.jar usermod -p "${!key}" "${groups[@]}" "$user" >/dev/null 2>&1; then
    echo "User ready: $user (groups: $(printf '%s ' "${groups[@]}" | sed 's/-g //g; s/ $//' | grep . || echo __ANON__))"
  else
    echo "Couldn't create user: $user"
  fi
done

# Certificates made in advance get their groups the same way, matched by name.
for entry in ${USER_GROUPS:-}; do
  name=${entry%%:*}
  [[ " ${USERS:-} " == *" $name "* ]] && continue
  is_revoked_name "$name" && continue
  mapfile -t groups < <(group_args "$name")
  java -jar utils/UserManager.jar usermod "${groups[@]}" "$name" >/dev/null 2>&1 &&
    echo "Groups ready: $name ($(echo "${entry#*:}" | tr ',' ' '))"
done

# REVOKE: delete the user, so they can't enroll again, and revoke every
# certificate the server issued them. init-certs.sh has already revoked any
# certificate made in advance.
if [[ -n "${REVOKE:-}" ]]; then
  admin=(--cert-type P12 --cert "$FILES/${ADMIN_CERT_NAME}.p12:${ADMIN_CERT_PASS}")
  api=https://localhost:8443/Marti/api/certadmin/cert
  for attempt in $(seq 1 60); do
    [[ "$(curl -sk "${admin[@]}" -o /dev/null -w '%{http_code}' "$api/active")" == 200 ]] && break
    sleep 5
  done
  for name in $REVOKE; do
    [[ "$name" == "$ADMIN_CERT_NAME" ]] && continue
    java -jar utils/UserManager.jar usermod -D "$name" >/dev/null 2>&1 || true
    ids=$(curl -sk "${admin[@]}" "$api/active" | NAME="$name" python3 -c '
import json, os, re, sys
name = os.environ["NAME"]
certs = json.load(sys.stdin).get("data", [])
# userDn holds the username for enrolled certificates, or a full DN.
print(",".join(str(c["id"]) for c in certs
               if c.get("userDn") == name or re.search(r"(^|,)\s*CN=" + re.escape(name) + r"\s*(,|$)", c.get("userDn", ""))))' 2>/dev/null || true)
    if [[ -n "$ids" ]]; then
      curl -sk "${admin[@]}" -X DELETE -o /dev/null "$api/revoke/$ids"
      echo "Revoked enrolled certificates for $name (IDs $ids)"
    fi
    echo "Locked out: $name"
  done
fi

wait "$server"

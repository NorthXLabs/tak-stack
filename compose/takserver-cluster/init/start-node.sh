#!/usr/bin/env bash
# start-node.sh config|messaging|api|plugins
# Starts one TAK Server cluster node from the standard TAK Server image, with
# the same settings as compose/takserver. Safe on every start.
#
# The release ships each role's start script (config/takserver-config-cluster.sh
# and so on). Upstream's cluster images put those next to takserver.war with a
# cluster setenv.sh; this does the same at start, then patches what Kubernetes
# would otherwise provide.
set -euo pipefail
role=${1:?usage: start-node.sh config|messaging|api|plugins}
: "${POSTGRES_PASSWORD:?}" "${TAKSERVER_CERT_PASS:?}" "${CA_PASS:?}" "${ADMIN_CERT_NAME:?}"
: "${LDAP_URL:?The cluster takes its users from a directory. Set LDAP_URL in compose/takserver/config/local.env (see compose/openldap).}"

# The same CoreConfig.xml as the single server.
source /init/build-coreconfig.sh

# The federation truststore: our own root and the CAs in config/federation/.
# The single server's init-certs.sh writes the same file into the shared
# certificates volume; each node builds its own copy instead, so nothing else
# has to run first.
if [[ "${FEDERATION:-false}" == true ]]; then
  rm -f fed-truststore.jks
  keytool -importcert -noprompt -alias own-root -file "$FILES/root-ca.pem" \
    -keystore fed-truststore.jks -storepass "$CA_PASS" >/dev/null
  for f in /federation/*.pem; do
    [[ -f "$f" ]] || continue
    awk -v out="/tmp/fed-$(basename "$f" .pem)" '
      /-----BEGIN CERTIFICATE-----/ { n++; file = out "-" n ".crt" }
      file { print > file }
      /-----END CERTIFICATE-----/ { file = "" }' "$f"
  done
  for crt in /tmp/fed-*.crt; do
    [[ -f "$crt" ]] || continue
    keytool -importcert -noprompt -alias "$(basename "$crt" .crt)" -file "$crt" \
      -keystore fed-truststore.jks -storepass "$CA_PASS" >/dev/null
  done
  sed -i "s|truststoreFile=\"$FILES/fed-truststore.jks\"|truststoreFile=\"/opt/tak/fed-truststore.jks\"|" CoreConfig.xml
fi

# Cluster mode, without Kubernetes: nodes share state through the Ignite
# servers and pass messages to each other through NATS.
sed -i 's|^</Configuration>|    <cluster enabled="true" kubernetes="false" natsURL="nats://nats:4222"/>\n</Configuration>|' CoreConfig.xml

# Find the Ignite servers by name. On Kubernetes (IGNITE_NAMESPACE set), ask
# the Kubernetes API instead, as upstream does: it returns the current Ignite
# pods behind the takserver-ignite Service each time, where a name looked up
# once can point at pods that no longer exist.
if [[ -n "${IGNITE_NAMESPACE:-}" ]]; then
  discovery="clusterKubernetes=\"true\" igniteClusterNamespace=\"$IGNITE_NAMESPACE\""
else
  discovery='clusterKubernetes="false" igniteHost="ignite"'
fi
cat > TAKIgniteConfig.xml <<EOF
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<TAKIgniteConfiguration xmlns="http://bbn.com/marti/xml/config"
    clusterEnabled="true" $discovery/>
EOF

# File users: each node keeps its own UserAuthenticationFile.xml, and changes
# made on one node don't reliably reach the others. So write the same file on
# every node, at every start: the admin certificate, and the groups of
# certificates made in advance (CLIENT_CERTS, such as the feeds). People sign
# in through the directory.
fingerprint=$(openssl x509 -in "$FILES/${ADMIN_CERT_NAME}.pem" -noout -fingerprint -sha256 | cut -d= -f2)
{
  echo '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
  echo '<UserAuthenticationFile xmlns="http://bbn.com/marti/xml/bindings">'
  echo "    <User identifier=\"${ADMIN_CERT_NAME}\" fingerprint=\"$fingerprint\" passwordHashed=\"false\" role=\"ROLE_ADMIN\">"
  echo '        <groupList>__ANON__</groupList>'
  echo '    </User>'
  for entry in ${USER_GROUPS:-}; do
    name=${entry%%:*}
    [[ " ${USERS:-} " == *" $name "* || " ${REVOKE:-} " == *" $name "* ]] && continue
    echo "    <User identifier=\"$name\" passwordHashed=\"false\">"
    for g in $(echo "${entry#*:}" | tr ',' ' '); do echo "        <groupList>$g</groupList>"; done
    echo '    </User>'
  done
  echo '</UserAuthenticationFile>'
} > UserAuthenticationFile.xml

# Lay out the files the way the cluster start scripts expect them. The image
# makes scripts read-only, so replace rather than overwrite.
rm -f setenv.sh enable_admin.sh
cp setenv-cluster.sh setenv.sh
cp utils/UserManager.jar UserManager.jar
# The messaging script registers the admin certificate once a log file says the
# node started. The file above already has it, and that log isn't written here.
printf '#!/bin/sh\n' > enable_admin.sh

# Outgoing federation. In cluster mode TAK Server turns every outgoing
# connection off when it loads its configuration, so that the first node to
# start doesn't open them all. Turning one on through the API gives it to one
# messaging node. TAK Server is meant to move it to another node when that one
# stops, but in testing it didn't, so ask again every 30 seconds. While a running
# node holds the connection, TAK Server ignores the request.
enable_outgoing() {
  sleep 180
  while true; do
    for peer in ${FEDERATE_WITH:-}; do
      curl -sk -o /dev/null -X POST --cert-type P12 --cert "$FILES/${ADMIN_CERT_NAME}.p12:${ADMIN_CERT_PASS}" \
        "https://localhost:8443/Marti/api/outgoingconnectionstatus/${peer%:*}:${peer##*:}?newStatus=true" || true
    done
    sleep 30
  done
}

echo "Starting cluster node: $role"
case "$role" in
  config)    exec sh config/takserver-config-cluster.sh ;;
  messaging) exec sh messaging/takserver-messaging-cluster.sh ;;
  api)
    if [[ "${FEDERATION:-false}" == true && -n "${FEDERATE_WITH:-}" ]]; then enable_outgoing & fi
    exec sh API/takserver-api-cluster.sh ;;
  # The plugin manager's cluster profile (k8cluster) only finds Ignite through
  # Kubernetes. Its localcluster profile is cluster mode without Kubernetes, but
  # looks for Ignite on 127.0.0.1, so this node shares an Ignite server's network.
  plugins)
    # Plugin jars and their settings, from the plugins/ folder.
    mkdir -p lib conf/plugins
    find /plugins -maxdepth 1 -name '*.jar' -exec cp {} lib/ \;
    find /plugins -maxdepth 1 -name '*.yaml' -exec cp {} conf/plugins/ \;
    sed 's/spring.profiles.active=k8cluster/spring.profiles.active=localcluster/' takserver-plugins-cluster.sh > takserver-plugins-local.sh
    exec sh takserver-plugins-local.sh ;;
  *) echo "usage: start-node.sh config|messaging|api|plugins" >&2; exit 2 ;;
esac

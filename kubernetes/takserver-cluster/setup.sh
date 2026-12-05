#!/usr/bin/env bash
# Prepares a Kubernetes cluster (minikube) to run the TAK Server from
# compose/takserver in cluster mode: loads the images, and creates the
# namespace, ConfigMaps and Secrets the manifests use. Safe to run as often as
# you like; it replaces what it created before.
set -euo pipefail
cd "$(dirname "$0")"
TS=../../compose/takserver
NS=tak

[[ -f $TS/.env && -f $TS/config/secrets.env ]] || { echo "Set up and start compose/takserver first." >&2; exit 1; }
version=$(grep '^TAK_VERSION=' $TS/.env | cut -d= -f2)
kubectl get nodes >/dev/null 2>&1 || { echo "No Kubernetes cluster. Start one first (see README.md)." >&2; exit 1; }
docker volume inspect takserver_tak-certs >/dev/null 2>&1 ||
  { echo "compose/takserver hasn't created its certificates yet. Start it once." >&2; exit 1; }

# Images. The cluster can't pull them from a registry, so copy them in from
# Docker. The Ignite image is built from compose/takserver-cluster/ignite;
# Docker's cache makes that quick when nothing has changed.
docker build -q --build-arg TAK_VERSION="$version" -t "tak-stack/takserver-ignite:$version" ../../compose/takserver-cluster/ignite >/dev/null
# Copy each image again when Docker has a newer build of it.
for image in takserver takserver-db takserver-ignite; do
  ref="tak-stack/$image:$version"
  built=$(docker image inspect -f '{{.Created}}' "$ref")
  loaded=$(minikube ssh -- sudo crictl inspecti -o go-template --template '{{.info.imageSpec.created}}' "docker.io/$ref" 2>/dev/null | tr -d '\r' || true)
  if [[ "$loaded" != "$built" ]]; then
    echo "Loading $ref into the cluster (a few minutes)"
    minikube image load --overwrite "$ref"
  fi
done

kubectl apply -f namespace.yaml >/dev/null

# Settings: the repository defaults, then local.env on top, as Compose reads
# them. Later lines win, so keep the last value of each setting.
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
cat $TS/config/takserver.env $TS/config/local.env 2>/dev/null |
  grep -E '^[A-Z_]+=' |
  awk -F= '{ v[$1] = $0; if (!($1 in seen)) { order[++n] = $1; seen[$1] = 1 } }
           END { for (i = 1; i <= n; i++) print v[order[i]] }' > "$work/settings.env"
# Federation isn't set up here: it needs its own port and outside names.
sed -i.bak 's/^FEDERATION=.*/FEDERATION=false/' "$work/settings.env"
echo "TAK_VERSION=$version" >> "$work/settings.env"
# Nodes find Ignite through the Kubernetes API, in this namespace.
echo "IGNITE_NAMESPACE=$NS" >> "$work/settings.env"

apply() { kubectl -n $NS create "$@" --dry-run=client -o yaml | kubectl apply -f - >/dev/null; }

apply configmap takserver-settings --from-env-file="$work/settings.env"
apply secret generic takserver-passwords --from-env-file=$TS/config/secrets.env

# The start scripts the nodes and database run.
apply configmap takserver-scripts \
  --from-file=$TS/init/build-coreconfig.sh \
  --from-file=$TS/init/start-database.sh \
  --from-file=../../compose/takserver-cluster/init/start-node.sh

# The Ignite servers' configuration.
apply configmap ignite-config --from-file=ignite-config.xml

# Certificates: only the files the server needs, not the root CA's key.
# fed-truststore.jks is read even with federation off.
mkdir "$work/certs"
files="takserver.jks truststore-active.jks intermediate-signing.jks intermediate.pem intermediate.key
       root-ca.pem fed-truststore.jks all-cas.crl root-ca.crl intermediate.crl admin.p12 admin.pem"
docker run --rm --entrypoint tar -v takserver_tak-certs:/c:ro "tak-stack/takserver:$version" \
  -C /c -cf - --ignore-failed-read $files 2>/dev/null | tar -C "$work/certs" -xf -
apply secret generic takserver-certs --from-file="$work/certs"

echo "Release:     TAK Server $version"
echo "Namespace:   $NS"
echo "Directory:   $(grep '^LDAP_URL=' "$work/settings.env" | cut -d= -f2-)"
echo
echo "Ready. Stop the single server, then start the cluster:"
echo "  (cd $TS && docker compose stop takserver tak-database)"
echo "  kubectl apply -f ."
